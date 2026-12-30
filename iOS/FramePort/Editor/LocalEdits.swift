import UIKit
import CoreImage
import ImageIO

enum MaskKind: String, CaseIterable, Codable, Sendable {
    case face = "面部补光", skin = "皮肤", person = "人物", sky = "天空", background = "背景"
    case linear = "渐变", radial = "圆形", brush = "画笔"

    var detected: Bool { ![Self.linear, .radial, .brush].contains(self) }
}

struct MaskStroke: Codable, Equatable, Sendable {
    var erase: Bool
    var width: Int
    var points: [CGPoint]
}

struct SpotFix: Codable, Equatable, Sendable {
    var target: CGPoint
    var sample: CGPoint
    var size: Int
}

struct LocalMask: Codable, Equatable, Sendable {
    var kind: MaskKind
    // 自动识别仅保存灰度选区。画笔轨迹与几何选区以原始方向下的左上角为原点。
    var map: Data?
    var center = CGPoint(x: 0.5, y: 0.35)
    var end = CGPoint(x: 0.5, y: 0.72)
    var radius = 235
    var inverted = false
    var feather = 24
    var ev = 0
    var warmth = 0
    var saturation = 0
    var texture = 0
    var strokes: [MaskStroke] = []

    var active: Bool {
        (kind != .brush || inverted || !strokes.isEmpty) && (ev != 0 || warmth != 0 || saturation != 0 || texture != 0)
    }

    // 对当前选区整体反选，包括此前的补笔和擦除。之后新增的笔划仍按加笔、橡皮语义工作。
    mutating func invertSelection() {
        inverted.toggle()
        for i in strokes.indices { strokes[i].erase.toggle() }
    }

    func raster(width w: Int, height h: Int) throws -> CGImage {
        let gray = CGColorSpaceCreateDeviceGray()
        guard w > 0, h > 0, w <= 8192, h <= 8192,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: gray, bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
            throw Note("无法生成选区，请降低导出尺寸。")
        }
        let box = CGRect(x: 0, y: 0, width: w, height: h)
        let unit = min(box.width, box.height) / 1000
        let base: CGFloat = inverted ? 1 : 0
        let soft = CGFloat(min(100,max(0,feather))) / 100
        ctx.setFillColor(gray: base, alpha: 1)
        ctx.fill(box)
        if kind.detected {
            guard let map, let src = CGImageSourceCreateWithData(map as CFData, nil),
                  let pic = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1024
                  ] as CFDictionary) else { throw Note("选区数据不可用，请重新识别。") }
            ctx.interpolationQuality = .high
            if inverted { ctx.setBlendMode(.difference) }
            ctx.draw(pic,in: box)
            ctx.setBlendMode(.normal)
        }
        ctx.translateBy(x: 0, y: box.height)
        ctx.scaleBy(x: 1, y: -1)
        func at(_ pt: CGPoint) -> CGPoint { CGPoint(x: pt.x * box.width, y: pt.y * box.height) }
        let gradient = CGGradient(colorSpace: gray, colorComponents: [1-base,1,base,1], locations: [0,1], count: 2)!
        let extend: CGGradientDrawingOptions = [.drawsBeforeStartLocation,.drawsAfterEndLocation]
        if kind == .linear {
            let a = at(center), b = at(end)
            if hypot(a.x-b.x,a.y-b.y) > 0.5 {
                let t = (1 - soft) * 0.43
                ctx.drawLinearGradient(gradient, start: CGPoint(x: a.x+(b.x-a.x)*t, y: a.y+(b.y-a.y)*t),
                    end: CGPoint(x: b.x+(a.x-b.x)*t, y: b.y+(a.y-b.y)*t), options: extend)
            }
        } else if kind == .radial {
            let r = CGFloat(radius) * unit
            ctx.drawRadialGradient(gradient, startCenter: at(center), startRadius: r*(1-soft)*0.995,
                                   endCenter: at(center), endRadius: r, options: extend)
        }
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for stroke in strokes {
            guard let point = stroke.points.first else { continue }
            let thickness = max(1, unit * CGFloat(stroke.width))
            let color: CGFloat = stroke.erase ? 0 : 1
            ctx.setLineWidth(thickness)
            ctx.setStrokeColor(gray: color, alpha: 1)
            ctx.setFillColor(gray: color, alpha: 1)
            if stroke.points.count == 1 {
                let pt = at(point)
                ctx.fillEllipse(in: CGRect(x: pt.x-thickness/2, y: pt.y-thickness/2, width: thickness, height: thickness))
            } else {
                ctx.beginPath()
                ctx.move(to: at(point))
                for p in stroke.points.dropFirst() { ctx.addLine(to: at(p)) }
                ctx.strokePath()
            }
        }
        guard let output = ctx.makeImage() else { throw Note("无法读取蒙版。") }
        return output
    }

    func mask(in extent: CGRect) throws -> CIImage {
        // 原尺寸导出重新栅格化轨迹，超大画面限制单通道缓冲，避免与显影缓存抢占内存。
        let scale = min(1,8192 / max(extent.width,extent.height))
        let pix = try raster(width: max(1,Int((extent.width*scale).rounded())),
                             height: max(1,Int((extent.height*scale).rounded())))
        var result = CIImage(cgImage: pix, options: [.colorSpace: NSNull()])
            .transformed(by: CGAffineTransform(a: extent.width/CGFloat(pix.width),b: 0,c: 0,
                d: extent.height/CGFloat(pix.height),tx: extent.minX,ty: extent.minY))
        if feather > 0 && (kind.detected || !strokes.isEmpty) {
            let radius = min(extent.width,extent.height) * CGFloat(feather) * 0.00016
            result = result.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: extent)
        }
        return result
    }
}

struct LocalEdits: Codable, Equatable, Sendable {
    var layers: [LocalMask] = []
    var fixes: [SpotFix] = []
    var empty: Bool { layers.isEmpty && fixes.isEmpty }

    static func texture(_ image: CIImage, _ value: Int) -> CIImage {
        if value == 0 { return image }
        let radius = max(0.85, max(image.extent.width,image.extent.height)/650)
        let input = image.clampedToExtent()
        if value < 0 {
            let smooth = input.applyingGaussianBlur(sigma: radius)
            return image.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: smooth, kCIInputTimeKey: min(0.75,Double(-value)*0.0075)
            ]).cropped(to: image.extent)
        }
        return input.applyingFilter("CIUnsharpMask", parameters: [
            kCIInputRadiusKey: radius, kCIInputIntensityKey: Double(value)*0.012
        ]).cropped(to: image.extent)
    }

    // 补光按最亮通道的余量收敛，三个通道共用同一增益，避免亮部偏色。
    // 在 Core Image 的线性工作空间生成小型查找表。0 仍为黑，1 仍为白。
    private static func fillLight(_ image: CIImage, ev: Int) -> CIImage {
        let n = 17
        let gain = exp2(Float(ev) / 100)
        let scale = (0..<n).map { Float($0) / Float(n-1) }
        var cube = [SIMD4<Float>]()
        cube.reserveCapacity(n*n*n)
        for b in scale {
            for g in scale {
                for r in scale {
                    let lift = gain / (1 + (gain - 1) * max(r,g,b))
                    cube.append(SIMD4(r*lift,g*lift,b*lift,1))
                }
            }
        }
        return image.applyingFilter("CIColorCube", parameters: [
            "inputCubeDimension": n, "inputCubeData": cube.withUnsafeBytes { Data($0) }
        ])
    }

    func apply(to original: CIImage) throws -> CIImage {
        var result = original
        let box = original.extent
        for spot in fixes {
            try Task.checkCancellation()
            let x = box.minX+spot.target.x*box.width, y = box.maxY-spot.target.y*box.height
            let r = CGFloat(spot.size)*min(box.width,box.height)/1000
            let sample = original.clampedToExtent().transformed(by: CGAffineTransform(
                translationX: (spot.target.x-spot.sample.x)*box.width, y: (spot.sample.y-spot.target.y)*box.height))
            let ramp = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: x,y: y), "inputRadius0": r*0.5, "inputRadius1": r,
                "inputColor0": CIColor.white, "inputColor1": CIColor.black
            ])?.outputImage
            guard let ramp else { throw Note("无法生成修复范围。") }
            result = sample.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: result, kCIInputMaskImageKey: ramp.cropped(to: box)
            ]).cropped(to: box)
        }
        for layer in layers where layer.active {
            try Task.checkCancellation()
            let mask = try layer.mask(in: box)
            var adjusted = Self.texture(result,layer.texture)
            if layer.ev > 0 && (layer.kind == .face || layer.kind == .skin) {
                adjusted = Self.fillLight(adjusted,ev:layer.ev)
            } else if layer.ev != 0 {
                adjusted = adjusted.applyingFilter("CIExposureAdjust", parameters: ["inputEV": Double(layer.ev)*0.01])
            }
            if layer.warmth != 0 {
                adjusted = adjusted.applyingFilter("CITemperatureAndTint", parameters: [
                    "inputNeutral": CIVector(x: CGFloat(6500 + layer.warmth*21), y: 0),
                    "inputTargetNeutral": CIVector(x: 6500,y: 0)
                ])
            }
            if layer.saturation != 0 {
                adjusted = adjusted.applyingFilter("CIColorControls", parameters: [
                    kCIInputSaturationKey: 1 + Double(layer.saturation)*0.01
                ])
            }
            result = adjusted.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: result, kCIInputMaskImageKey: mask
            ]).cropped(to: box)
        }
        return result
    }
}
