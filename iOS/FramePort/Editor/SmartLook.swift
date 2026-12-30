import Foundation
import CoreImage
import ImageIO

// 每张照片都持有完整参数。删除个人滤镜、移除参考图或跨设备传输后仍可独立渲染。
struct SmartLook: Codable, Hashable, Sendable {
    enum Kind: String, Codable { case recommendation, reference }
    var version = 1
    var colorSpace = "sRGB"
    var name: String
    var kind: Kind
    var strength: Int
    var protectSkin: Bool
    var syncLight: Bool
    // 按暗部、中间调、高光排列。偏移量以 8 位 sRGB 为单位，饱和度是倍率。
    let warmth: [Double]
    let tint: [Double]
    let light: [Double]
    let saturation: Double
    // 仅组合配方写入 v2 字段。原有智能效果使用自身强度，外层滑杆控制组合后的总强度。
    var sourceStrength: Int?
    var professional: [Int]?

    static func combining(_ source: SmartLook?, with color: ProColor?) -> SmartLook? {
        guard var color, source?.professional == nil else { return nil }
        // 黑白场在 Android 属于基础滑杆。纹理依赖相邻像素，均不写入便携色彩配方。
        color[44] = 0
        color[45] = 0
        color[46] = 0
        guard color.valid, !color.isEmpty else { return nil }
        var value = source ?? SmartLook(name:"专业调色",kind:.recommendation,strength:0,
            protectSkin:color[47]==0,syncLight:false,warmth:[0,0,0],tint:[0,0,0],light:[0,0,0],saturation:1)
        value.sourceStrength = value.strength
        value.strength = 100
        value.version = 2
        value.professional = color.parameters
        return value
    }

    static let size = 17
    static let maxBytes = 16_384
    static func title(_ value: String) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.unicodeScalars.count <= 24,
              !trimmed.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else {
            throw Note("请填写 1–24 个字符的滤镜名称。")
        }
        return trimmed
    }

    var valid: Bool {
        if version == 2 {
            guard let professional, let sourceStrength, (0...100).contains(sourceStrength),
                  let color = ProColor(parameters:professional), !color.isEmpty,
                  color[44]==0, color[45]==0, color[46]==0 else { return false }
        } else if version != 1 || professional != nil || sourceStrength != nil { return false }
        guard colorSpace == "sRGB", (try? Self.title(name)) == name,
              (0...100).contains(strength), (0.25...1.75).contains(saturation) else { return false }
        return [warmth, tint, light].allSatisfy { band in
            band.count == 3 && band.allSatisfy { $0.isFinite && abs($0) <= 64 }
        }
    }

    // 同名推荐会随照片而变化。识别已选方案时允许用户另调强度和开关。
    func samePalette(as other: SmartLook?) -> Bool {
        guard let other else { return false }
        return kind == other.kind && warmth == other.warmth && tint == other.tint
            && light == other.light && saturation == other.saturation
            && professional == other.professional && sourceStrength == other.sourceStrength
    }

    static func decode(_ data: Data) throws -> SmartLook {
        guard data.count <= maxBytes, let value = try? JSONDecoder().decode(Self.self, from: data), value.valid else {
            throw Note("无法识别此配方，请选择星辰导出的 v1 或 v2 JSON 文件。")
        }
        return value
    }

    static func read(_ url: URL) throws -> SmartLook {
        let secure = url.startAccessingSecurityScopedResource()
        defer { if secure { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try decode(handle.read(upToCount: maxBytes + 1) ?? Data())
    }

    // 亮度与色度分离。权重连续地跨越三个亮度段，避免在天空和肤色上产生断层。
    private func transform(_ r: Double, _ g: Double, _ b: Double, protect: Bool) -> SIMD3<Double> {
        let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let dark = bounded((0.5 - y) / 0.32)
        let bright = bounded((y - 0.5) / 0.32)
        func blend(_ samples: [Double]) -> Double {
            (dark * samples[0] + (1 - dark - bright) * samples[1] + bright * samples[2]) / 255
        }
        let w = blend(warmth) * 0.5, t = blend(tint)
        let rgb = SIMD3(r, g, b)
        // 从偏色中扣除其亮度分量，关闭同步明暗时不会因加暖或偏绿而整体变亮。
        let delta = SIMD3(w, -t, -w) - SIMD3(repeating: 0.1404 * w - 0.7152 * t)
        let color = delta + (rgb - SIMD3(repeating: y)) * (saturation - 1)
        var shield = 0.0
        if protect {
            let span = r - b
            let hue = (g - b) / max(0.001, span)
            shield = bounded((span - 0.025) / 0.10) * bounded((0.72 - span) / 0.22)
                * bounded((hue + 0.12) / 0.30) * bounded((0.86 - hue) / 0.24)
                * bounded((y - 0.06) / 0.14)
        }
        let exposure = syncLight ? blend(light) * (1 - 0.28 * shield) : 0
        let amount = Double(sourceStrength ?? strength) / 100 * bounded(min(y, 1 - y) * 8)
        let result = rgb + (color * (1 - 0.85 * shield) + SIMD3(repeating: exposure)) * amount
        return SIMD3(bounded(result.x), bounded(result.y), bounded(result.z))
    }

    // Core Image 需要 RGBA，标准 .cube 使用 RGB，二者都按红色通道最快变化。
    // 预览按两个步骤各自的肤色设置渲染。导出通用 cube 时显式关闭两步的保护。
    func table(protect: Bool? = nil) -> [Float] {
        let n = Self.size, scale = Double(n - 1)
        var rgba = [Float]()
        rgba.reserveCapacity(n * n * n * 4)
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n {
                    let v = transform(Double(r) / scale, Double(g) / scale, Double(b) / scale, protect: protect ?? protectSkin)
                    rgba.append(Float(v.x))
                    rgba.append(Float(v.y))
                    rgba.append(Float(v.z))
                    rgba.append(1)
                }
            }
        }
        if let professional, var color = ProColor(parameters:professional) {
            if protect == false { color[47] = 1 }
            return color.table(after:rgba,amount:Double(strength)/100)
        }
        return rgba
    }

    func fileData(cube: Bool) throws -> Data {
        guard valid else { throw Note("配方参数无效，请重新选择效果。") }
        if !cube { return try JSONEncoder().encode(self) }
        let rgba = table(protect: false)
        var text = "# Xingchen sRGB\nLUT_3D_SIZE \(Self.size)\n"
        for i in stride(from: 0, to: rgba.count, by: 4) {
            text += "\(rgba[i]) \(rgba[i + 1]) \(rgba[i + 2])\n"
        }
        return Data(text.utf8)
    }
}

private func bounded(_ x: Double, _ minValue: Double = 0, _ maxValue: Double = 1) -> Double {
    max(minValue, min(maxValue, x))
}

enum SmartScene: String, CaseIterable, Sendable {
    case portrait = "人像", sunset = "日落", snow = "雪景", night = "夜景", daylight = "自然光"

    var choices: [String] {
        switch self {
        case .portrait: ["自然肤色", "奶油", "日系"]
        case .sunset: ["暖金", "电影感", "柔光"]
        case .snow: ["清透", "冷白", "蓝调"]
        case .night: ["黑金", "霓虹", "低饱和"]
        case .daylight: ["自然", "通透", "氛围"]
        }
    }
    var reason: String {
        switch self {
        case .portrait: "保留肤色层次"
        case .sunset: "保留橙金高光"
        case .snow: "提亮雪地细节"
        case .night: "保留夜色与灯光"
        case .daylight: "平衡画面明暗"
        }
    }

    static let more = ["自然", "通透", "氛围", "胶片", "暖调", "冷调"]
}

struct SmartAnalysis: Sendable {
    let scene: SmartScene
    let levels: [Double]
    let warmth: [Double]
    let tint: [Double]
    let color: Double
    let face: Double?

    // 只读取低分辨率 sRGB 数据。阴影或高光样本很少时向全局色温收缩。
    init(rgba: [UInt8], face: Double?) {
        let count = Double(rgba.count / 4)
        var hist = [Int](repeating: 0, count: 256)
        var warm = [Double](repeating: 0, count: 3), magenta = warm, weight = warm
        var globalWarm = 0.0, globalTint = 0.0, spread = 0.0, snow = 0.0, gold = 0.0, dark = 0.0
        for i in stride(from: 0, to: rgba.count, by: 4) {
            let r = Double(rgba[i]), g = Double(rgba[i + 1]), b = Double(rgba[i + 2])
            let y = (54 * r + 183 * g + 19 * b) / 256
            let c = max(r, g, b) - min(r, g, b)
            hist[Int(y.rounded())] += 1
            if y < 42 { dark += 1 }
            if y > 168 && c < 55 && b + 9 >= r { snow += 1 }
            if y > 82 && r - b > 50 && r - g > 12 && g > b { gold += 1 }
            spread += c
            globalWarm += r - b
            globalTint += (r + b) / 2 - g
            let low = bounded((127.5 - y) / 81.6), high = bounded((y - 127.5) / 81.6)
            for k in 0...2 {
                let fraction = k == 0 ? low : k == 2 ? high : 1 - low - high
                warm[k] += (r - b) * fraction
                magenta[k] += ((r + b) / 2 - g) * fraction
                weight[k] += fraction
            }
        }
        func percentile(_ portion: Double) -> Double {
            var seen = 0
            for (idx, n) in hist.enumerated() {
                seen += n
                if Double(seen) >= count * portion { return Double(idx) }
            }
            return 255
        }
        let p = [percentile(0.10), percentile(0.5), percentile(0.90)]
        levels = p
        color = spread / count
        warmth = (0...2).map { (warm[$0] + globalWarm * 0.10) / (weight[$0] + count * 0.10) }
        tint = (0...2).map { (magenta[$0] + globalTint * 0.10) / (weight[$0] + count * 0.10) }
        self.face = face
        if face != nil { scene = .portrait }
        else if p[1] < 47 || (p[1] < 80 && dark > count * 0.34) { scene = .night }
        else if gold > count * 0.09 || (gold > count * 0.035 && p[1] < 120) { scene = .sunset }
        else if snow > count * 0.30 && p[1] > 135 { scene = .snow }
        else { scene = .daylight }
    }

    static func measure(_ image: CGImage, face: Double? = nil) throws -> SmartAnalysis {
        let scale = min(1, 256 / Double(max(image.width, image.height)))
        let width = max(1, Int(Double(image.width) * scale)), height = max(1, Int(Double(image.height) * scale))
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        try bytes.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                throw Note("暂时无法分析这张照片。")
            }
            let box = CGRect(x: 0, y: 0, width: width, height: height)
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(box)
            context.draw(image, in: box)
        }
        return SmartAnalysis(rgba: bytes, face: face)
    }

    func advice(for reference: SmartAnalysis) -> String? {
        if reference.levels[1] < 44 { return "参考图偏暗，建议先仅匹配颜色" }
        if abs(reference.levels[1] - levels[1]) > 80 { return "明暗差异较大，可降低匹配强度" }
        if reference.warmth.contains(where: { abs($0) > 70 }) || reference.color > 100 {
            return "参考图色彩浓烈，建议降低匹配强度"
        }
        return nil
    }

    func matching(_ reference: SmartAnalysis) -> SmartLook {
        func difference(_ target: [Double], _ source: [Double], gain: Double, limit: Double) -> [Double] {
            (0...2).map { bounded((target[$0] - source[$0]) * gain, -limit, limit) }
        }
        // 用分位点的差值近似匹配反差。限制相邻点斜率，极端明暗差也不会发生影调反转。
        var light = difference(reference.levels, levels, gain: 0.68, limit: 40)
        for i in [0, 2] { light[i] = bounded(light[i], light[1] - 32, light[1] + 32) }
        return SmartLook(name: "参考图调色", kind: .reference, strength: 65, protectSkin: true, syncLight: false,
                         warmth: difference(reference.warmth, warmth, gain: 0.82, limit: 60),
                         tint: difference(reference.tint, tint, gain: 0.72, limit: 34), light: light,
                         saturation: bounded((reference.color + 18) / (color + 18), 0.45, 1.55))
    }

    private static let styles: [String: ([Double], [Double], [Double], Double)] = [
        "自然肤色": ([1,5,3], [0,2,0], [5,7,-3], 1.01),
        "奶油": ([9,16,12], [2,4,1], [16,14,-4], 0.78),
        "日系": ([-19,-10,-4], [-5,-4,-2], [17,14,5], 0.84),
        "暖金": ([4,24,37], [-1,-4,-7], [-5,4,6], 1.12),
        "电影感": ([-28,-5,26], [-7,1,-4], [-10,-5,4], 0.83),
        "柔光": ([7,11,6], [4,6,2], [20,10,-10], 0.86),
        "清透": ([-12,-4,-2], [-4,-1,0], [-9,4,10], 1.08),
        "冷白": ([-10,-17,-8], [0,-2,-1], [0,10,6], 0.68),
        "蓝调": ([-32,-23,-11], [4,2,-1], [-6,-4,3], 1.01),
        "黑金": ([0,20,40], [0,-4,-8], [-9,-1,8], 0.63),
        "霓虹": ([-24,-10,5], [9,14,8], [3,10,4], 1.27),
        "低饱和": ([-4,1,5], [1,1,0], [9,5,0], 0.42),
        "自然": ([0,2,1], [0,0,0], [1,4,1], 1.02),
        "通透": ([-6,-3,0], [-3,0,0], [-10,4,10], 1.14),
        "氛围": ([-18,3,16], [8,9,4], [-3,-7,3], 0.91),
        "胶片": ([0,14,21], [5,0,-4], [13,-2,-5], 0.81),
        "暖调": ([14,28,26], [-2,-2,0], [1,4,1], 1.05),
        "冷调": ([-25,-24,-12], [0,0,-2], [0,2,2], 0.96)
    ]

    func recommendation(_ name: String, scene: SmartScene) -> SmartLook {
        let (warm, magenta, base, saturation) = Self.styles[name] ?? ([0,0,0], [0,0,0], [0,0,0], 1)
        let goal: Double = scene == .night ? 54 : scene == .snow ? 188 : scene == .sunset ? 108 : 122
        let mid = scene == .portrait ? face.map { $0 * 255 } ?? levels[1] : levels[1]
        let lift = bounded(((scene == .portrait ? 150 : goal) - mid) * 0.27, -11, scene == .portrait ? 23 : 14)
        let contrast = bounded((166 - levels[2] + levels[0]) * 0.08, -6, 8)
        let light = [base[0] + lift * 0.6 - contrast, base[1] + lift, base[2] + contrast]
        return SmartLook(name: name, kind: .recommendation, strength: 85, protectSkin: scene == .portrait, syncLight: true,
                         warmth: warm, tint: magenta, light: light, saturation: saturation)
    }
}
