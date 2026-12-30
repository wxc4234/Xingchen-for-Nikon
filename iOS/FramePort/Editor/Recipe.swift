import Foundation

enum Film: String, CaseIterable, Codable, Identifiable {
    case clear = "通透", cream = "奶油", blossom = "蜜桃", sun = "暖阳", soft = "柔光"
    case sea = "海盐", grove = "森绿", amber = "琥珀", mist = "蓝灰"
    case tea = "拿铁", street = "街拍", cloud = "晴空", night = "霓虹", tungsten = "灯火"
    case cinema = "青橙", silver = "银幕", warmFilm = "暖胶片", cyanFilm = "青负片", rose = "玫瑰棕"
    // 保留旧配方标识和渲染方式，升级时已有图库的颜色保持不变。
    case neutral = "原图", shore = "晴海", ember = "日落", forest = "青森", portrait = "柔肤"
    case negative = "负片", faded = "旧时光", chrome = "铬黄", vivid = "鲜明", instant = "拍立得"
    case noir = "黑金", mono = "银盐", tonal = "雾灰", sepia = "棕褐"
    var id: String { rawValue }
}

enum Ratio: String, CaseIterable, Codable {
    case free = "自由", original = "原比例", square = "1:1", post = "4:5", portrait = "3:4", print = "3:2"
    case verticalPrint = "2:3", wide = "16:9", story = "9:16", cinema = "2.39:1"
    var aspect: Double? {
        switch self {
        case .free, .original: nil
        case .square: 1
        case .post: 0.8
        case .portrait: 0.75
        case .print: 1.5
        case .verticalPrint: 2 / 3
        case .wide: 16 / 9
        case .story: 9 / 16
        case .cinema: 2.39
        }
    }
}

enum Border: String, CaseIterable, Codable {
    case off = "无边框", paper = "白边", black = "黑边", details = "参数卡", postcard = "明信片", cinema = "宽银幕"
}

enum Signature: String, CaseIterable, Codable {
    case left = "左下", center = "居中", right = "右下"
}

struct Framing: Codable, Equatable {
    var ratio = Ratio.original
    var turns = 0
    var mirror = false
    var straight = 0.0
    var zoom = 1.0
    // 相对坐标不依赖预览分辨率，导出时可以在原图中复现同一构图。
    var x = 0.5
    var y = 0.5
    var window: CropWindow?
    var keystone: Keystone?
}

struct Grade: Codable, Equatable {
    var film: Film = .neutral
    var strength = 1.0
    var cubeID: UUID?
    var auto = false
    var autoStrength: Double?
    var autoMix: Double {
        get { autoStrength ?? 0.85 }
        set { autoStrength = newValue }
    }
    var exposure = 0.0
    var brilliance = 0.0
    var contrast = 0.0
    var highlights = 0.0
    var shadows = 0.0
    var saturation = 0.0
    var vibrance = 0.0
    var warmth = 0.0
    var tint = 0.0
    var sharpness = 0.0
    var vignette = 0.0
    var grain = 0.0
    var noise = 0.0
    // 与基础调节、旧滤镜独立，旧配方缺少该字段时保持原来的渲染路径。
    var smart: SmartLook?
    var pro: ProColor?
}

struct Recipe: Codable, Equatable {
    var raw = RAWOptions()
    var grade = Grade()
    var crop = Framing()
    var border = Border.off
    var text = ""
    var signature = Signature.right
    var showDate = false
    // 旧版本的配方没有这个字段。关闭相机水印后，恢复之前选的边框。
    var cameraMark: CameraMark?
    var local: LocalEdits?

    var hasDecoration: Bool {
        border != .off || !text.isEmpty || showDate || cameraMark != nil
    }

    // 同步调色时默认保留每张照片自己的裁剪和署名。
    func applying(_ source: Recipe, full: Bool) -> Recipe {
        var value = self
        if full {
            value = source
            value.raw.cameraPreview = raw.cameraPreview
            // 修复采样点和蒙版只对原片有效。全量粘贴也不能覆盖目标照片的局部工作。
            value.local = local
            value.crop.keystone = crop.keystone
            // 只借用版式。手填参数专属于这一张，不能跟随配方套到别的照片。
            value.cameraMark?.custom = cameraMark?.custom
            return value
        }
        value.grade = source.grade
        return value
    }
}

struct SavedLook: Identifiable, Codable {
    var id = UUID()
    let name: String
    let grade: Grade
}

struct Cube: Sendable {
    let dimension: Int
    let data: Data

    init(file: URL) throws {
        guard let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes <= 16_777_216 else {
            throw Note("LUT 文件太大，请选择 16 MB 以内的 .cube。")
        }
        try self.init(text: String(contentsOf: file, encoding: .utf8))
    }

    init(text: String) throws {
        var size = 0
        var values = [Float]()
        let invalid = Note("需要标准 RGB 3D LUT，尺寸 2–65，范围 0–1。")
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.prefix { $0 != "#" }.split(whereSeparator: \.isWhitespace)
            guard let key = parts.first else { continue }
            switch key.uppercased() {
            case "TITLE": continue
            case "LUT_3D_SIZE":
                guard size == 0, parts.count == 2, let n = Int(parts[1]), (2...65).contains(n) else { throw invalid }
                size = n
                values.reserveCapacity(n * n * n * 4)
            case "DOMAIN_MIN", "DOMAIN_MAX":
                let limit: Float = key.uppercased() == "DOMAIN_MAX" ? 1 : 0
                guard parts.count == 4, parts.dropFirst().allSatisfy({ Float($0) == limit }) else { throw invalid }
            default:
                guard size > 0, parts.count == 3, values.count < size * size * size * 4 else { throw invalid }
                for part in parts {
                    guard let n = Float(part), n.isFinite, abs(n) <= 16 else { throw invalid }
                    values.append(n)
                }
                values.append(1)
            }
        }
        guard size > 0, values.count == size * size * size * 4 else { throw invalid }
        dimension = size
        data = values.withUnsafeBytes { Data($0) }
    }
}
