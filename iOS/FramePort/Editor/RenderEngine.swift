import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import CryptoKit

enum ExportKind: String, CaseIterable {
    case jpg = "JPEG", heic = "HEIC", png = "PNG", tiff = "TIFF", original = "原文件"
    var ext: String { self == .jpg ? "jpg" : rawValue.lowercased() }
}

actor RenderEngine {
    static let shared = RenderEngine()
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var lastSource: (id: UUID, size: Int, options: RAWOptions, image: CIImage)?
    private var proxy: (id: UUID, size: Int, options: RAWOptions, image: CIImage)?
    private var sensor: (id: UUID, white: Double, boost: Double, noise: Double)?
    private var plans: [UUID: (raw: RAWOptions, plan: AutoTone)] = [:]
    private var lut: (id: UUID, cube: Cube)?
    private var smartTable: (look: SmartLook, data: Data)?
    private var proTable: (color: ProColor, data: Data)?
    private let thumbs = NSCache<NSString, UIImage>()
    private let space = CGColorSpace(name: CGColorSpace.sRGB)!

    init() { thumbs.totalCostLimit = 45 * 1024 * 1024 }

    func releasePreviews() {
        SceneVision.releasePreviews()
        thumbs.removeAllObjects()
        lastSource = nil
        proxy = nil
        sensor = nil
        lut = nil
        smartTable = nil
        proTable = nil
        plans.removeAll()
        context.clearCaches()
    }

    private func source(_ photo: Shot, limit: Int, rawOptions: RAWOptions, live: Bool = false) throws -> CIImage {
        if live, let saved = lastSource, saved.id == photo.id, saved.size >= limit {
            let small: CIImage
            if let proxy, proxy.id == saved.id, proxy.options == saved.options, proxy.size == limit {
                small = proxy.image
            } else {
                small = materialize(saved.image.limited(to: limit))
                proxy = (photo.id, limit, saved.options, small)
            }
            if saved.options == rawOptions { return small }
            if photo.profile?.mode == .native, saved.options.cameraPreview != true, rawOptions.cameraPreview != true,
               saved.options.optics == rawOptions.optics,
               saved.options.recover == rawOptions.recover {
                return liveRAW(small, shot: photo, from: saved.options, to: rawOptions)
            }
        }
        if limit > 0, let cached = lastSource, cached.id == photo.id, cached.size == limit, cached.options == rawOptions {
            return cached.image
        }
        let maxSide = max(photo.width, photo.height)
        let image: CIImage
        if photo.raw && rawOptions.cameraPreview == true {
            // 不允许 ImageIO 在预览缺失时自动另做显影，以免把系统颜色误显示为机内色彩。
            guard let preview = RAWProfile.embedded(photo.original, maxSide: limit > 0 ? limit : maxSide) else {
                throw Note("这张 NEF 没有可用的机内预览，请切回「RAW 显影」。")
            }
            image = preview
        } else if photo.profile?.mode == .native {
            image = try RAWProfile.develop(photo, options: rawOptions, maxSide: limit, live: live)
        } else if photo.raw {
            guard limit > 0, let preview = RAWProfile.preview(photo.original, maxSide: limit) else {
                throw Note("这张 RAW 无法在本机显影，请导出原文件或选择配套 JPEG。")
            }
            image = preview
        } else {
            guard let src = CGImageSourceCreateWithURL(photo.original as CFURL, nil) else { throw Note("原文件不可用") }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: !photo.raw,
                kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
                kCGImageSourceThumbnailMaxPixelSize: limit > 0 ? limit : maxSide,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else {
                throw Note("无法解码这张照片，可从图库分享原文件。")
            }
            image = CIImage(cgImage: cg)
        }
        // RAW 的 CIImage 是延迟求值的。先把预览解码到半精度缓存，后续调色不再反复解码。
        let base = photo.raw && limit > 0 && limit <= 2048 ? materialize(image) : image
        if !live && limit > 0 && limit <= 2048 {
            lastSource = (photo.id, limit, rawOptions, base)
            proxy = nil
        }
        return base
    }

    // 拖动中在上一次真实显影结果上实时预估曝光、色温和增强的增量。
    // 手指离开时禁用此路径，CIRAWFilter 从 NEF 重新计算高光恢复、光学修正等结果。
    private func liveRAW(_ image: CIImage, shot: Shot, from old: RAWOptions, to next: RAWOptions) -> CIImage {
        var p = image
        if old.ev != next.ev {
            p = p.applyingFilter("CIExposureAdjust", parameters: ["inputEV": next.ev - old.ev])
        }
        if old.temperature != next.temperature || old.boost != next.boost || old.noise != next.noise {
            if sensor?.id != shot.id, let raw = CIRAWFilter(imageURL: shot.original) {
                sensor = (shot.id, Double(raw.neutralTemperature), Double(raw.boostAmount), Double(raw.luminanceNoiseReductionAmount))
            }
            let white = sensor?.white ?? 5500
            if old.temperature != next.temperature {
                let start = old.temperature == 0 ? white : old.temperature
                let end = next.temperature == 0 ? white : next.temperature
                p = p.applyingFilter("CITemperatureAndTint", parameters: [
                    "inputNeutral": CIVector(x: end, y: 0), "inputTargetNeutral": CIVector(x: start, y: 0)
                ])
            }
            if old.boost != next.boost {
                let base = sensor?.boost ?? 0.5
                let delta = min(1, max(0, base + next.boost)) - min(1, max(0, base + old.boost))
                p = p.applyingFilter("CIColorControls", parameters: ["inputContrast": 1 + delta * 0.18,
                                                                     "inputSaturation": 1 + delta * 0.12])
            }
            if old.noise != next.noise {
                let base = sensor?.noise ?? 0
                let delta = (next.noise > 0 ? next.noise : base) - (old.noise > 0 ? old.noise : base)
                if delta > 0 { p = p.applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": delta * 0.035]) }
                else { p = p.applyingFilter("CISharpenLuminance", parameters: ["inputSharpness": -delta * 0.28]) }
            }
        }
        return p.cropped(to: image.extent)
    }

    private func materialize(_ image: CIImage) -> CIImage {
        guard let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB),
              let pixels = context.createCGImage(image, from: image.extent, format: .RGBAh, colorSpace: space) else { return image }
        return CIImage(cgImage: pixels)
    }

    private func style(_ photo: CIImage, grade: Grade) throws -> CIImage {
        if let id = grade.cubeID {
            if lut?.id != id { lut = (id, try Cube(file: Paths.lut(id))) }
            guard let cube = lut?.cube else { throw Note("找不到此 LUT") }
            return photo.applyingFilter("CIColorCubeWithColorSpace", parameters: [
                "inputCubeDimension": cube.dimension, "inputCubeData": cube.data, "inputColorSpace": space
            ])
        }
        switch grade.film {
        case .neutral: return photo
        case .shore: return photo.toned(0.94, 1.14, 0.04, -480).applyingFilter("CIVibrance", parameters: ["inputAmount": 0.35])
        case .ember: return photo.toned(1.07, 1.16, 0.02, 1250)
        case .forest: return photo.toned(1.12, 0.82, -0.01, -400, -14)
        case .portrait: return photo.toned(0.92, 0.9, 0.055, 400, 7)
        case .negative: return photo.toned(1.13, 0.93, 0.025, 270, -5).applyingFilter("CIToneCurve", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0.085), "inputPoint1": CIVector(x: 0.25, y: 0.245),
            "inputPoint2": CIVector(x: 0.5, y: 0.55), "inputPoint3": CIVector(x: 0.75, y: 0.82),
            "inputPoint4": CIVector(x: 1, y: 0.965)
        ])
        case .faded: return photo.applyingFilter("CIPhotoEffectFade")
        case .chrome: return photo.applyingFilter("CIPhotoEffectChrome")
        case .vivid: return photo.toned(1.12, 1.25, 0, 0)
        case .instant: return photo.applyingFilter("CIPhotoEffectInstant")
        case .noir: return photo.applyingFilter("CIPhotoEffectNoir")
        case .mono: return photo.applyingFilter("CIPhotoEffectMono")
        case .tonal: return photo.applyingFilter("CIPhotoEffectTonal")
        case .sepia: return photo.applyingFilter("CISepiaTone", parameters: ["inputIntensity": 0.82])
        default:
            guard let style = FilmPalette.style(grade.film) else { return photo }
            return style.apply(grade.film, to: photo)
        }
    }

    func optimization(for photo: Shot, recipe: Recipe, live: Bool = false) throws -> AutoTone? {
        guard recipe.grade.auto else { return nil }
        if let known = plans[photo.id], live || known.raw == recipe.raw { return known.plan }
        // 用同一尺寸的原片做分析，不受屏幕、选中滤镜、缩略图或导出尺寸影响。
        let previous = lastSource, previousProxy = proxy
        defer { lastSource = previous; proxy = previousProxy }
        let small = try source(photo, limit: 760, rawOptions: recipe.raw)
        guard let stats = TonalStats.measure(small, context: context) else { throw Note("暂时无法分析这张照片。") }
        let plan = AutoTone(stats: stats)
        if plans.count >= 48, let old = plans.keys.first { plans[old] = nil }
        plans[photo.id] = (recipe.raw, plan)
        return plan
    }

    private func develop(_ source: CIImage, recipe: Recipe, plan: AutoTone?) throws -> CIImage {
        let g = recipe.grade
        // 局部选区锚定在 EXIF 方向校正后的原片，所有几何变换均在其后应用。
        var p = try recipe.local?.apply(to: source) ?? source
        if let plan {
            let styled = g.strength > 0 && (g.film != .neutral || g.cubeID != nil)
            p = plan.render(p, amount: g.autoMix, styled: styled)
        }
        if g.noise > 0 { p = p.applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": g.noise * 0.08]) }
        if g.exposure != 0 { p = p.applyingFilter("CIExposureAdjust", parameters: ["inputEV": g.exposure]) }
        if g.highlights != 0 || g.shadows != 0 {
            p = p.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputHighlightAmount": 1 + g.highlights, "inputShadowAmount": g.shadows
            ])
        }
        if g.strength > 0 && (g.film != .neutral || g.cubeID != nil) {
            let film = try style(p, grade: g)
            p = g.strength == 1 ? film : p.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: film, kCIInputTimeKey: g.strength
            ])
        }
        if g.contrast != 0 || g.saturation != 0 || g.brilliance != 0 || g.warmth != 0 || g.tint != 0 {
            p = p.toned(1 + g.contrast, 1 + g.saturation, g.brilliance * 0.32, g.warmth * 2200, g.tint * 65)
        }
        if g.vibrance != 0 { p = p.applyingFilter("CIVibrance", parameters: ["inputAmount": g.vibrance]) }
        if g.sharpness > 0 {
            p = p.applyingFilter("CISharpenLuminance", parameters: ["inputSharpness": g.sharpness * 1.6])
        }
        p = p.cropped(to: source.extent)
        if let correction = recipe.crop.keystone { p = correction.correct(p) }
        p = p.framed(recipe.crop)
        if g.vignette > 0 {
            p = p.applyingFilter("CIVignetteEffect", parameters: [
                "inputCenter": CIVector(x: p.extent.midX, y: p.extent.midY),
                "inputRadius": min(p.extent.width, p.extent.height) * 0.45, "inputIntensity": g.vignette * 1.8
            ])
        }
        if g.grain > 0, let noise = CIFilter(name: "CIRandomGenerator")?.outputImage {
            let opacity = g.grain * 0.24
            let gray = noise.cropped(to: p.extent).applyingFilter("CIColorControls", parameters: ["inputSaturation": 0])
                .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: opacity)])
            p = gray.applyingFilter("CISoftLightBlendMode", parameters: ["inputBackgroundImage": p])
        }
        // 放在原有成像链路末端、边框和水印之前，预览与原尺寸导出走同一条路径。
        if let look = g.smart, look.strength > 0, look.valid {
            if smartTable?.look != look {
                smartTable = (look, look.table().withUnsafeBytes { Data($0) })
            }
            if let table = smartTable {
                p = p.applyingFilter("CIColorCubeWithColorSpace", parameters: [
                    "inputCubeDimension": SmartLook.size, "inputCubeData": table.data, "inputColorSpace": space
                ])
            }
        }
        if let pro = g.pro, !pro.isEmpty {
            if proTable?.color != pro {
                proTable = (pro, pro.table().withUnsafeBytes { Data($0) })
            }
            if let table = proTable {
                p = p.applyingFilter("CIColorCubeWithColorSpace", parameters: [
                    "inputCubeDimension": ProColor.side, "inputCubeData": table.data, "inputColorSpace": space
                ])
            }
            p = LocalEdits.texture(p, pro[46])
        }
        return p
    }

    // 只分析已裁切的图像，排除旧智能效果和所有装饰。保留用户的手动调色与 RAW 设置。
    func analyze(_ shot: Shot, recipe: Recipe) throws -> SmartAnalysis {
        var clean = recipe
        clean.grade.smart = nil
        clean.cameraMark = nil
        clean.border = .off
        clean.text = ""
        clean.showDate = false
        guard let image = try render(shot, clean, limit: 760, live: true).cgImage else {
            throw Note("无法分析当前照片。")
        }
        // 场景推荐只看主体人脸。街景中的小人脸不影响原有自动优化的独立判断。
        let face = TonalStats.measure(CIImage(cgImage: image), context: context)?
            .faces.first(where: { $0.bounds.width >= 0.16 })?.brightness
        return try SmartAnalysis.measure(image, face: face)
    }

    func reference(_ photo: Shot) throws -> (SmartAnalysis, UIImage) {
        // 本机图库允许用已调好的色彩作参考，排除边框与水印对色彩统计的干扰。
        var recipe = photo.recipe
        recipe.border = .off
        recipe.cameraMark = nil
        recipe.text = ""
        recipe.showDate = false
        let image = try render(photo, recipe, limit: 512)
        guard let cg = image.cgImage else { throw Note("无法读取参考图，请重新选择。") }
        return try (SmartAnalysis.measure(cg), image)
    }

    func reference(_ url: URL) throws -> (SmartAnalysis, UIImage) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw Note("无法读取参考图，请重新选择。") }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 512,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw Note("参考图解码失败，请尝试 JPEG 或 HEIC 照片。")
        }
        return try (SmartAnalysis.measure(image), UIImage(cgImage: image))
    }

    private func raster(_ p: CIImage, photo: Shot, recipe: Recipe, limit: Int) throws -> UIImage {
        guard let cg = context.createCGImage(p, from: p.extent, format: .RGBA8, colorSpace: space) else {
            throw Note("照片处理失败，请降低输出尺寸。")
        }
        let image = UIImage(cgImage: cg)
        if let mark = recipe.cameraMark {
            let fields = mark.custom ?? photo.automaticFields
            if !fields.isEmpty {
                return try CameraMat.draw(image, fields: fields, mark: mark, context: context, limit: limit,
                                          photo: photo, recipe: recipe)
            }
        }
        if recipe.border == .off && recipe.text.isEmpty && !recipe.showDate { return image }
        return Mat.draw(image, photo: photo, recipe: recipe)
    }

    func render(_ photo: Shot, _ recipe: Recipe, limit: Int = 1440, live: Bool = false) throws -> UIImage {
        try Task.checkCancellation()
        // 缓存键只保留摘要，避免同时为每个滤镜缩略图保留整份蒙版和笔触。
        var key: NSString?
        if limit > 0 && limit <= 400 && !live, let encoded = try? JSONEncoder.sorted.encode(recipe) {
            let digest = Data(SHA256.hash(data: encoded)).base64EncodedString()
            key = "\(photo.id.uuidString)-\(limit)-\(digest)" as NSString
        }
        if let key, let thumb = thumbs.object(forKey: key) { return thumb }
        let plan = try optimization(for: photo, recipe: recipe, live: live)
        let original = try source(photo, limit: limit, rawOptions: recipe.raw, live: live)
        let image = try develop(original, recipe: recipe, plan: plan)
        try Task.checkCancellation()
        let result = try raster(image, photo: photo, recipe: recipe, limit: limit)
        if let key { thumbs.setObject(result, forKey: key, cost: Int(result.size.width * result.size.height) * 4) }
        return result
    }

    func export(_ photo: Shot, kind: ExportKind, limit: Int, quality: Double, url: URL) throws {
        try Task.checkCancellation()
        if kind == .original {
            try FileManager.default.copyItem(at: photo.original, to: url)
            return
        }
        guard photo.width * photo.height <= 65_000_000 || limit > 0 else { throw Note("照片过大，请选择 4096 像素或分享原文件。") }
        // 先按原画幅做裁剪，再约束含边框的最终长边，避免预览分辨率进入导出流程。
        let decode = limit > 0 && !photo.raw ? min(max(photo.width, photo.height), limit * 3) : 0
        let plan = try optimization(for: photo, recipe: photo.recipe)
        let base = try source(photo, limit: decode, rawOptions: photo.recipe.raw)
        var image = try develop(base, recipe: photo.recipe, plan: plan)
        if limit > 0 { image = image.limited(to: limit) }
        if kind == .tiff {
            guard photo.recipe.raw.cameraPreview != true else {
                throw Note("机内预览无法提供 16 位显影数据，请切回「RAW 显影」。")
            }
            guard !photo.recipe.hasDecoration else {
                throw Note("16 位 TIFF 不叠加边框与水印，请关闭装饰或选择 JPEG / HEIC。")
            }
            try context.writeTIFFRepresentation(of: image.settingProperties([:]), to: url, format: .RGBA16, colorSpace: space)
            return
        }
        let final = try raster(image, photo: photo, recipe: photo.recipe, limit: limit)
        guard let cg = final.cgImage else { throw Note("生成图片失败") }
        // 从像素创建新的图片，不把原始 GPS、序列号等元数据传到分享文件。
        var output = CIImage(cgImage: cg)
        if limit > 0 { output = output.limited(to: limit) }
        let options = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): quality]
        switch kind {
        case .jpg: try context.writeJPEGRepresentation(of: output, to: url, colorSpace: space, options: options)
        case .heic: try context.writeHEIFRepresentation(of: output, to: url, format: .RGBA8, colorSpace: space, options: options)
        case .png: try context.writePNGRepresentation(of: output, to: url, format: .RGBA8, colorSpace: space)
        case .original, .tiff: break
        }
    }
}

private extension JSONEncoder {
    static var sorted: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return encoder
    }
}

private extension CIImage {
    func toned(_ contrast: Double, _ saturation: Double, _ brightness: Double, _ warmth: Double, _ tint: Double = 0) -> CIImage {
        let result = applyingFilter("CIColorControls", parameters: [
            "inputContrast": contrast, "inputSaturation": saturation, "inputBrightness": brightness
        ])
        if warmth == 0 && tint == 0 { return result }
        return result.applyingFilter("CITemperatureAndTint", parameters: [
            "inputNeutral": CIVector(x: 6500 + warmth, y: tint), "inputTargetNeutral": CIVector(x: 6500, y: 0)
        ])
    }

    func framed(_ c: Framing) -> CIImage {
        var p = oriented([.up, .right, .down, .left][c.turns % 4])
        if c.mirror { p = p.oriented(.upMirrored) }
        if c.straight != 0 { p = p.applyingFilter("CIStraightenFilter", parameters: ["inputAngle": -c.straight * .pi / 180]) }
        let e = p.extent
        // 预览框用左上角坐标，Core Image 以左下角为原点。只在光栅化前转换并取整。
        let box = c.selection(in: e.size)
        let w = max(1, box.width.rounded()), h = max(1, box.height.rounded())
        let rect = CGRect(x: e.minX + min(e.width - w, max(0, box.minX.rounded())),
                          y: e.minY + min(e.height - h, max(0, (e.height - box.maxY).rounded())),
                          width: w, height: h)
        return p.cropped(to: rect).transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
    }

    func limited(to pixels: Int) -> CIImage {
        let factor = CGFloat(pixels) / max(extent.width, extent.height)
        guard factor < 1 else { return self }
        let scaled = applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": factor, "inputAspectRatio": 1])
        return scaled.cropped(to: CGRect(x: 0, y: 0, width: floor(extent.width * factor), height: floor(extent.height * factor)))
    }
}
