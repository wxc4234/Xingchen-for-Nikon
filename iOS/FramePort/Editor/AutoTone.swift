import CoreImage
import CoreML
import Vision

// 只保留归一化的人脸区域和亮度，不存储人脸图像或身份信息。
struct FaceLight {
    let bounds: CGRect
    let brightness: Double
}

struct TonalStats {
    let low: Double
    let mid: Double
    let high: Double
    let white: Double
    let deep: Double
    let clipped: Double
    let color: Double
    let neutral: SIMD3<Double>
    let faces: [FaceLight]

    static func measure(_ source: CIImage, context: CIContext) -> TonalStats? {
        let e = source.extent
        let scale = min(1, 380 / max(e.width, e.height))
        let width = max(1, Int(e.width * scale)), height = max(1, Int(e.height * scale))
        let box = CGRect(x: 0, y: 0, width: width, height: height)
        let reduced = source.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let image = context.createCGImage(reduced, from: box, format: .RGBA8, colorSpace: colorSpace) else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let ready = pixels.withUnsafeMutableBytes { data -> Bool in
            guard let buffer = CGContext(data: data.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                         bytesPerRow: width * 4, space: colorSpace,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            buffer.draw(image, in: box)
            return true
        }
        guard ready else { return nil }
        var bins = [Int](repeating: 0, count: 256)
        var intensity = [UInt8](repeating: 0, count: width * height)
        var saturation = 0.0
        var gray = SIMD3<Double>.zero
        var neutralCount = 0
        let count = Double(width * height)
        for i in 0..<(width * height) {
            let r = Int(pixels[4 * i]), g = Int(pixels[4 * i + 1]), b = Int(pixels[4 * i + 2])
            let y = (54 * r + 183 * g + 19 * b + 128) >> 8
            bins[y] += 1
            intensity[i] = UInt8(y)
            let spread = max(r, g, b) - min(r, g, b)
            saturation += Double(spread) / 255
            if spread < 21 && y > 85 && y < 224 {
                gray += SIMD3<Double>(Double(r - y), Double(g - y), Double(b - y)) / 255
                neutralCount += 1
            }
        }
        func percentile(_ q: Double) -> Double {
            var seen = 0
            for (i, n) in bins.enumerated() {
                seen += n
                if Double(seen) >= q * count { return Double(i) / 255 }
            }
            return 1
        }
        let boxes = detectedFaces(image).filter { $0.confidence >= 0.45 && $0.boundingBox.width > 0.055 }
            .map(\.boundingBox).sorted { $0.width > $1.width }.prefix(6)
        let faces: [FaceLight] = boxes.compactMap { face in
            let inside = face.insetBy(dx: face.width * 0.18, dy: face.height * 0.16)
            let x0 = max(0, Int(inside.minX * CGFloat(width))), x1 = min(width, Int(inside.maxX * CGFloat(width)))
            let y0 = max(0, Int((1 - inside.maxY) * CGFloat(height))), y1 = min(height, Int((1 - inside.minY) * CGFloat(height)))
            guard x1 > x0, y1 > y0 else { return nil }
            var region = [UInt8]()
            for y in y0..<y1 { region.append(contentsOf: intensity[(y * width + x0)..<(y * width + x1)]) }
            region.sort()
            let light = Double(region[Int(Double(region.count) * 0.56)]) / 255
            return FaceLight(bounds: face, brightness: light)
        }
        return TonalStats(low: percentile(0.08), mid: percentile(0.50), high: percentile(0.92), white: percentile(0.985),
                          deep: Double(bins[0...38].reduce(0, +)) / count,
                          clipped: Double(bins[250...255].reduce(0, +)) / count,
                          color: saturation / count, neutral: Double(neutralCount) > count * 0.08
                            ? gray / Double(neutralCount) : .zero, faces: faces)
    }

    private static func detectedFaces(_ image: CGImage) -> [VNFaceObservation] {
        func detect(onCPU: Bool) throws -> [VNFaceObservation] {
            let request = VNDetectFaceRectanglesRequest()
            if onCPU {
                for case .cpu(let cpu) in MLComputeDevice.allComputeDevices {
                    request.setComputeDevice(.cpu(cpu), for: .main)
                }
            }
            try VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])
            return request.results ?? []
        }
        #if !targetEnvironment(simulator)
        if let hits = try? detect(onCPU: false) { return hits }
        #endif
        return (try? detect(onCPU: true)) ?? []
    }
}

struct AutoTone {
    enum Scene: String {
        case portrait = "人像", backlit = "逆光人像", night = "夜景", day = "自然光"
        case contrast = "大光比", bright = "明亮场景", flat = "低对比", dim = "弱光"
    }

    let scene: Scene
    let shadows: Double
    let midtones: Double
    let highlights: Double
    let whites: Double
    let vibrance: Double
    let gains: SIMD3<Double>
    let faces: [FaceLight]

    var caption: String {
        switch scene {
        case .portrait: "人像 · 保留肤色层次，轻调面部亮度"
        case .backlit: "逆光人像 · 提亮面部，压住背景高光"
        case .night: "夜景 · 保留暗部，缓和灯光"
        case .day: "自然光 · 平衡明暗，保持自然色彩"
        case .contrast: "大光比 · 提升阴影细节，保护高光"
        case .bright: "明亮场景 · 保持通透，减轻高光溢出"
        case .flat: "低对比 · 增加明暗层次和色彩"
        case .dim: "弱光 · 适度提亮中间调"
        }
    }

    init(stats s: TonalStats) {
        func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
            min(high, max(low, value))
        }
        let night = s.mid < 0.245 && (s.deep > 0.32 || s.high < 0.56)
        let bright = s.mid > 0.66 && s.low > 0.25
        let flat = s.high - s.low < 0.56
        let hard = s.high - s.low > 0.72 || (s.low < 0.17 && s.white > 0.90)
        if let face = s.faces.first {
            scene = s.white > 0.86 && (face.brightness < 0.59 || s.high - face.brightness > 0.29) ? .backlit : .portrait
        } else if night { scene = .night }
        else if bright { scene = .bright }
        else if hard { scene = .contrast }
        else if s.mid < 0.37 { scene = .dim }
        else if flat { scene = .flat }
        else { scene = .day }
        faces = s.faces

        // 对亮调照片和夜景都不追求中灰。亮部压缩有上限，避免整片天空发灰。
        let risk = clamp((s.white - 0.85) * 0.30 + s.clipped * 0.28, 0, 0.066)
        if night {
            shadows = clamp((0.145 - s.low) * 0.17, 0.003, 0.025)
            midtones = 0.024
            highlights = -risk * 0.74
        } else if bright {
            shadows = flat ? -0.038 : -0.016
            midtones = -clamp((s.mid - 0.69) * 0.16, 0, 0.035) - (flat ? 0.011 : 0)
            highlights = (flat ? 0.014 : 0) - risk * 0.8
        } else {
            let center = clamp((0.51 - s.mid) * 0.29, -0.036, 0.091)
            let lift = hard ? clamp((0.23 - s.low) * 0.30, 0.015, 0.069) : 0.008
            let deepen = flat ? min(0.045, (0.60 - (s.high - s.low)) * 0.18) : 0
            shadows = clamp(lift + center * 0.43 - deepen, -0.04, 0.085)
            midtones = clamp(center + (scene == .backlit ? 0.016 : 0.006), -0.038, 0.10)
            highlights = clamp(center * 0.30 + deepen * 0.70 - risk, -0.064, 0.045)
        }
        whites = -min(0.021, risk * 0.33)
        let color = clamp((0.15 - s.color) * 1.05 + 0.028, -0.064, 0.16)
        vibrance = color * (night ? 0.35 : s.faces.isEmpty ? 1 : 0.45) + (bright && flat && s.color < 0.2 ? 0.055 : 0)
        var shifts = SIMD3<Double>.zero
        if !night && s.color < 0.23 {
            for component in 0..<3 { shifts[component] = clamp(-s.neutral[component] * 0.7, -0.025, 0.025) }
        }
        gains = shifts
    }

    func render(_ image: CIImage, amount: Double, styled: Bool) -> CIImage {
        let mix = min(1, max(0, amount)) * (styled ? 0.73 : 1)
        guard mix > 0 else { return image }
        var p = image.applyingFilter("CIToneCurve", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0),
            "inputPoint1": CIVector(x: 0.25, y: 0.25 + shadows * mix),
            "inputPoint2": CIVector(x: 0.5, y: 0.5 + midtones * mix),
            "inputPoint3": CIVector(x: 0.75, y: 0.75 + highlights * mix),
            "inputPoint4": CIVector(x: 1, y: 1 + whites * mix)
        ])
        if gains != .zero {
            p = p.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1 + gains.x * mix, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 1 + gains.y * mix, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 1 + gains.z * mix, w: 0)
            ])
        }
        if abs(vibrance) > 0.005 { p = p.applyingFilter("CIVibrance", parameters: ["inputAmount": vibrance * mix]) }
        let e = image.extent
        for face in faces {
            // 局部的柔边补光或减光只作用于脸部附近，避免为了提亮人物而过曝整个背景。
            let delta = 0.63 - face.brightness - midtones * mix
            let ev = min(0.55, max(-0.26, delta * 1.5)) * mix
            guard abs(ev) > 0.04 else { continue }
            let region = face.bounds
            let radius = max(region.width * e.width, region.height * e.height)
            let center = CIVector(x: e.minX + region.midX * e.width, y: e.minY + region.midY * e.height)
            guard let mask = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": center, "inputRadius0": radius * 0.26, "inputRadius1": radius * 0.94,
                "inputColor0": CIColor.white, "inputColor1": CIColor.black
            ])?.outputImage?.cropped(to: e) else { continue }
            let light = p.applyingFilter("CIExposureAdjust", parameters: ["inputEV": ev])
            p = light.applyingFilter("CIBlendWithMask", parameters: ["inputBackgroundImage": p, "inputMaskImage": mask])
        }
        return p.cropped(to: e)
    }
}
