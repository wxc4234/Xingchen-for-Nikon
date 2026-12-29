import Foundation
import ImageIO

enum MarkCanvas: String, Codable, CaseIterable {
    case fit = "自动", portrait = "3:4", story = "9:16", square = "1:1", landscape = "4:3", wide = "16:9"

    var ratio: (Int, Int)? {
        switch self {
        case .fit: nil
        case .portrait: (3, 4)
        case .story: (9, 16)
        case .square: (1, 1)
        case .landscape: (4, 3)
        case .wide: (16, 9)
        }
    }
}

enum MarkFont: String, Codable, CaseIterable {
    case classic = "经典", notes = "手记", magazine = "杂志", film = "胶片", cheese = "奶酪"
    case speed = "竞速", pixel = "像素", orbit = "星轨", summer = "夏日"

    var postScriptName: String? {
        switch self {
        case .classic: nil
        case .notes: "Kalam-Bold"
        case .magazine: "DMSerifDisplay-Italic"
        case .film: "SpaceMono-Bold"
        case .cheese: "Itim-Regular"
        case .speed: "BebasNeue-Regular"
        case .pixel: "VT323-Regular"
        case .orbit: "Audiowide-Regular"
        case .summer: "Pacifico-Regular"
        }
    }
}

enum MarkInk: String, Codable, CaseIterable {
    case snow = "月白", warm = "奶油", yellow = "明黄", orange = "胶片橙", peach = "樱花", ice = "冰蓝"
}

struct CameraMark: Codable, Equatable {
    var canvas = MarkCanvas.fit
    var custom: CaptureFields?
    var blur = 0.67
    // 新字段均可省略，旧版本已保存的图库与配方直接沿用原来的排版。
    var typeface: MarkFont?
    var ink: MarkInk?
    var textScale: Double?
    var font: MarkFont {
        get { typeface ?? .classic }
        set { typeface = newValue == .classic ? nil : newValue }
    }
    var color: MarkInk {
        get { ink ?? .snow }
        set { ink = newValue == .snow ? nil : newValue }
    }
    var scale: Double {
        get { min(1.22, max(0.8, textScale ?? 1)) }
        set { textScale = abs(newValue - 1) < 0.001 ? nil : min(1.22, max(0.8, newValue)) }
    }
}

// 存值时去掉单位，显示时再按照片详情或水印的排版添加。留空字段不占位置。
struct CaptureFields: Codable, Equatable {
    var camera = ""
    var focal = ""
    var aperture = ""
    var shutter = ""
    var iso = ""

    var isEmpty: Bool { camera.isEmpty && line.isEmpty }
    var isNikon: Bool { camera == "Nikon" || camera.hasPrefix("Nikon ") }
    var nikonModel: String { isNikon ? String(camera.dropFirst(5)).trimmingCharacters(in: .whitespaces) : "" }

    var line: String { parameters(compact: true) }
    var details: String { parameters(compact: false) }

    private func parameters(compact: Bool) -> String {
        let gap = compact ? "" : " "
        return [
            focal.isEmpty ? "" : focal + gap + "mm",
            aperture.isEmpty ? "" : (compact ? "f/" : "ƒ/") + aperture,
            shutter.isEmpty ? "" : shutter + gap + "s",
            iso.isEmpty ? "" : "ISO" + gap + iso
        ].filter { !$0.isEmpty }.joined(separator: compact ? " " : "   ")
    }

    // Nikon 在不同代机身上分别写入 Z50_2、Z 6_2、Z6III 等名称。
    static func cameraName(_ input: String, make: String = "") -> String {
        let plain = input.split(whereSeparator: { $0.isWhitespace || $0.isNewline || $0 == "\0" })
            .joined(separator: " ")
        let upper = plain.uppercased()
        let nikon = upper.hasPrefix("NIKON") || make.uppercased().hasPrefix("NIKON")
        var model = upper.replacingOccurrences(of: #"^NIKON(?: CORPORATION)?\s*"#, with: "", options: .regularExpression)
        model = model.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        if model.range(of: #"^Z\s*\d+(?:[ _-]?(?:II|III|2|3))?$"#, options: .regularExpression) != nil {
            let z = model.dropFirst().trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: #"[ _-]?III$|[ _-]3$"#, with: "III", options: .regularExpression)
                .replacingOccurrences(of: #"[ _-]?II$|[ _-]2$"#, with: "II", options: .regularExpression)
            return "Nikon Z " + z
        }
        if ["ZF", "Z F", "ZFC", "Z FC"].contains(model) { return model.contains("C") ? "Nikon Z fc" : "Nikon Z f" }
        guard nikon else { return String(plain.prefix(48)) }
        return model.isEmpty ? "Nikon" : "Nikon " + model.prefix(36)
    }

    // 处理 1/125 秒、0.6 秒和数秒的长曝光，避免将所有小于一秒的值强行取倒数。
    static func seconds(_ time: Double) -> String {
        guard time.isFinite, time > 0 else { return "" }
        let inverse = 1 / time
        if time < 1, inverse.isFinite, inverse <= 10_000_000,
           abs(inverse.rounded() - inverse) < max(0.008, inverse * 0.0005) {
            return "1/\(Int(inverse.rounded()))"
        }
        return decimal(time, digits: 6)
    }

    private static func decimal(_ value: Double, digits: Int = 2) -> String {
        guard value.isFinite, value > 0 else { return "" }
        let text = String(format: "%.*f", locale: Locale(identifier: "en_US_POSIX"), digits, value)
        let result = text.replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
        return result == "0" ? "" : result
    }

    // 兼容习惯直接粘贴 50mm、f/1.8、1/250s、ISO100 的输入。
    func validated() throws -> CaptureFields {
        var copy = self
        copy.camera = Self.cameraName(camera)
        func clean(_ input: String) -> String {
            input.lowercased().filter { !$0.isWhitespace }.replacingOccurrences(of: ",", with: ".")
        }
        func numeric(_ text: String, field: String, integer: Bool = false) throws -> String {
            guard !text.isEmpty else { return "" }
            guard text.range(of: integer ? #"^\d{1,9}$"# : #"^\d{1,8}(?:\.\d{1,6})?$"#, options: .regularExpression) != nil,
                  let number = Double(text), number > 0 else { throw Note("请检查\(field)，填入正数或留空。") }
            return Self.decimal(number, digits: 6)
        }
        copy.focal = try numeric(clean(focal).replacingOccurrences(of: "mm$", with: "", options: .regularExpression), field: "焦距")
        copy.aperture = try numeric(clean(aperture).replacingOccurrences(of: "^[ƒf]/?", with: "", options: .regularExpression), field: "光圈")
        copy.iso = try numeric(clean(iso).replacingOccurrences(of: "^iso", with: "", options: .regularExpression), field: "ISO", integer: true)
        let speed = clean(shutter).replacingOccurrences(of: "s$", with: "", options: .regularExpression)
        if speed.contains("/") {
            guard speed.range(of: #"^1/[1-9]\d{0,7}$"#, options: .regularExpression) != nil else {
                throw Note("快门请填 1/100 或 0.6 这样的秒数。")
            }
            copy.shutter = speed
        } else {
            copy.shutter = try numeric(speed, field: "快门")
        }
        guard !copy.isEmpty else { throw Note("请至少填一项，再应用水印。") }
        return copy
    }
}

extension CaptureFields {
    init(tiff: [CFString: Any], exif: [CFString: Any]) {
        self.init()
        camera = Self.cameraName(tiff[kCGImagePropertyTIFFModel] as? String ?? "",
                                 make: tiff[kCGImagePropertyTIFFMake] as? String ?? "")
        func number(_ key: CFString) -> Double? {
            let value = (exif[key] as? [NSNumber])?.first ?? exif[key] as? NSNumber
            guard let n = value?.doubleValue, n.isFinite, n > 0 else { return nil }
            return n
        }
        if let n = number(kCGImagePropertyExifFocalLength) { focal = Self.decimal(n) }
        if let n = number(kCGImagePropertyExifFNumber) { aperture = Self.decimal(n) }
        if let n = number(kCGImagePropertyExifExposureTime) { shutter = Self.seconds(n) }
        let base = number(kCGImagePropertyExifISOSpeedRatings)
        // 老式 ISO 字段在 65535 饱和时，优先采用 EXIF 2.3 的扩展字段。
        let extended = number(kCGImagePropertyExifISOSpeed) ?? number(kCGImagePropertyExifStandardOutputSensitivity)
            ?? number(kCGImagePropertyExifRecommendedExposureIndex)
        if let n = (base == 65535 ? extended : base ?? extended) { iso = Self.decimal(n.rounded()) }
    }

    init(legacyModel: String, settings: String) {
        self.init()
        camera = Self.cameraName(legacyModel)
        for item in settings.components(separatedBy: "   ") {
            let text = item.replacingOccurrences(of: " ", with: "")
            if text.hasSuffix("mm") { focal = String(text.dropLast(2)) }
            else if text.hasPrefix("ƒ/") { aperture = String(text.dropFirst(2)) }
            else if text.hasSuffix("s") { shutter = String(text.dropLast()) }
            else if text.hasPrefix("ISO") { iso = String(text.dropFirst(3)) }
        }
        if let valid = try? validated() { self = valid }
    }
}

extension Shot {
    var automaticFields: CaptureFields {
        let real = capture ?? CaptureFields(legacyModel: model, settings: settings)
        guard origin == .sample && real.isEmpty else { return real }
        // 仅内置演示图使用示例，用户导入的无 EXIF 照片始终留空。
        return CaptureFields(camera: "Nikon Z 50II", focal: "50", aperture: "1.8", shutter: "1/250", iso: "100")
    }

    var sampleFields: Bool {
        origin == .sample && (capture?.isEmpty ?? (model.isEmpty && settings.isEmpty))
    }

    func canApplyMark(_ mark: CameraMark?) -> Bool {
        if mark == nil { return recipe.cameraMark != nil }
        guard !raw || profile?.mode == .native else { return false }
        return !(recipe.cameraMark?.custom ?? automaticFields).isEmpty
    }

    func withMark(_ mark: CameraMark?) -> Recipe {
        var result = recipe
        result.cameraMark = mark
        result.cameraMark?.custom = recipe.cameraMark?.custom
        return result
    }
}
