import CoreImage
import simd

enum FilmGroup: String, CaseIterable {
    case picks = "常用", portraits = "人像", daily = "日常", travel = "风景", lowlight = "夜景", film = "胶片"
    case personal = "我的", previous = "旧版"

    var choices: [Film] {
        switch self {
        case .picks: [.clear, .cream, .sea, .warmFilm, .night]
        case .portraits: [.cream, .blossom, .sun, .soft, .rose]
        case .daily: [.clear, .tea, .street, .cloud, .sun]
        case .travel: [.sea, .grove, .amber, .mist, .cloud]
        case .lowlight: [.night, .tungsten, .cinema, .silver, .mist]
        case .film: [.warmFilm, .cyanFilm, .rose, .street, .silver]
        case .personal: []
        case .previous: [.shore, .ember, .forest, .portrait, .negative, .faded, .chrome, .vivid,
                         .instant, .noir, .mono, .tonal, .sepia]
        }
    }

    // 单张与批量共用同一份收藏顺序，兼容已经停用或重复的滤镜名。
    static func favorites(_ pinned: String) -> [Film] {
        var seen = Set<Film>()
        return pinned.split(separator: "|").compactMap { token in
            guard let film = Film(rawValue: String(token)), film != .neutral,
                  seen.insert(film).inserted else { return nil }
            return film
        }
    }

    func choices(pinned: String) -> [Film] {
        guard self == .personal || self == .picks else { return choices }
        let favorites = Self.favorites(pinned)
        return favorites + choices.filter { !favorites.contains($0) }
    }
}

extension Film {
    var startingStrength: Double {
        switch self {
        case .clear, .soft, .street, .mist, .cloud: 0.85
        case .cream, .blossom, .sun, .amber, .tea, .grove, .sea, .warmFilm: 0.78
        case .cinema, .rose, .cyanFilm, .night, .tungsten: 0.72
        default: 1
        }
    }

    var category: FilmGroup {
        if self == .neutral { return .picks }
        return FilmGroup.allCases.first { $0.choices.contains(self) } ?? .personal
    }
}

// 亮度锚点取 0、1/4、1/2、3/4、1，单位为 8 位显示值。暗部、中间调与亮部
// 分别做色彩分级。每个颜色区间再单独指定色相偏移（度）、饱和度变化（%）和亮度差。
struct FilmPalette {
    typealias RGB = SIMD3<Float>
    let levels: [Float]
    var chroma: Float
    var shadows: RGB
    var mids: RGB
    var lights: RGB
    let bands: [RGB]

    init(_ levels: [Float], _ saturation: Float, _ shadows: RGB, _ mids: RGB, _ lights: RGB,
         red: RGB = .zero, orange: RGB = .zero, yellow: RGB = .zero, green: RGB = .zero,
         cyan: RGB = .zero, blue: RGB = .zero, purple: RGB = .zero, magenta: RGB = .zero) {
        self.levels = levels.map { $0 / 255 }
        self.chroma = 1 + saturation / 100
        self.shadows = shadows / 255
        self.mids = mids / 255
        self.lights = lights / 255
        self.bands = [red, orange, yellow, green, cyan, blue, purple, magenta, red]
    }

    static func style(_ film: Film) -> FilmPalette? {
        switch film {
        case .clear:
            return Self([3, 64, 138, 201, 253], 5, [-2, 1, 4], [1, 1, 0], [1, 0, -1],
                        orange: [0,-6,5], yellow: [-3,-6,1], green: [6,-8,1], cyan: [3,3,4], blue: [-3,7,-4])
        case .cream:
            return Self([13, 77, 149, 207, 250], -13, [4, 2, 6], [8, 2, -3], [6, 2, -5],
                        red: [3,-4,4], orange: [-3,-7,11], yellow: [-9,-21,7], green: [-10,-22,8], blue: [-7,-12,8])
        case .blossom:
            return Self([9, 71, 147, 208, 251], -6, [0, 0, 6], [7, -2, 3], [4, -1, 2],
                        red: [-6,10,7], orange: [-6,-10,13], yellow: [-9,-32,8], green: [13,-28,5],
                        blue: [-6,-9,5], magenta: [4,9,5])
        case .sun:
            return Self([7, 69, 139, 204, 249], 0, [-5, 2, 6], [8, 3, -6], [9, 4, -10],
                        red: [4,4,2], orange: [-2,-8,6], yellow: [-10,-5,5], green: [-18,-11,3], blue: [-9,-18,6])
        case .soft:
            return Self([12, 76, 145, 201, 250], -10, [-4, 2, 6], [0, 2, 5], [2, 1, 1],
                        red: [1,3,5], orange: [-4,0,14], yellow: [8,-28,8], green: [18,-16,11], blue: [-9,-8,10])
        case .sea:
            return Self([5, 71, 142, 204, 253], 3, [-5, 4, 8], [-7, 5, 6], [4, 2, -2],
                        orange: [-1,-4,8], yellow: [-5,-17,4], green: [15,-20,0], cyan: [2,12,9], blue: [-14,10,11])
        case .grove:
            return Self([6, 54, 130, 201, 249], -5, [-5, 4, 3], [-1, 5, -4], [5, 2, -5],
                        red: [2,7,2], orange: [-4,3,9], yellow: [10,-15,2], green: [21,1,-12], cyan: [-12,-7,-7], blue: [-9,-21,-4])
        case .amber:
            return Self([4, 55, 128, 205, 247], 8, [-5, 0, 10], [10, 1, -5], [10, 2, -13],
                        red: [4,3,0], orange: [-2,1,7], yellow: [-18,6,0], green: [-20,-26,-6], blue: [-4,3,-12])
        case .mist:
            return Self([17, 69, 128, 188, 244], -22, [-6, 3, 12], [-8, 1, 11], [-1, 1, 6],
                        red: [2,10,2], orange: [-1,10,8], yellow: [-8,-15,0], green: [22,-24,-4], cyan: [8,-3,0], blue: [-8,9,-8])
        case .tea:
            return Self([15, 62, 131, 195, 245], -17, [7, 1, 1], [8, 4, -5], [5, 2, -6],
                        red: [7,9,2], orange: [-3,6,8], yellow: [-16,-16,2], green: [-22,-30,-10], blue: [-12,-28,6])
        case .street:
            return Self([5, 51, 128, 198, 246], -16, [-4, 2, 5], [0, -1, 0], [6, 2, -5],
                        red: [4,17,-1], orange: [2,4,4], yellow: [-7,-16,-3], green: [10,-22,-6], blue: [-10,1,-13])
        case .cloud:
            return Self([9, 78, 148, 213, 254], -6, [-3, 3, 8], [0, 3, 4], [0, 1, 4],
                        orange: [-4,1,8], yellow: [2,-15,3], green: [10,-8,5], cyan: [8,12,7], blue: [-2,16,4])
        case .night:
            return Self([3, 55, 133, 205, 249], 6, [-2, -1, 9], [5, -2, 9], [3, 0, -4],
                        red: [-9,9,1], orange: [-4,-6,4], yellow: [-17,-17,2], green: [20,-33,-5],
                        cyan: [6,18,7], blue: [-8,4,-5], purple: [5,16,0], magenta: [2,11,2])
        case .tungsten:
            return Self([8, 65, 133, 198, 242], -8, [-7, 3, 15], [-6, 4, 11], [16, 4, -15],
                        red: [14,-10,4], orange: [3,6,8], yellow: [-15,-6,5], green: [17,-30,-4],
                        cyan: [-10,4,0], blue: [-12,14,-3])
        case .cinema:
            return Self([7, 52, 124, 197, 244], -5, [-9, 6, 9], [-7, 4, 3], [12, 4, -9],
                        red: [7,11,2], orange: [-1,10,9], yellow: [-15,-12,0], green: [22,-27,-6],
                        cyan: [-4,5,-6], blue: [-21,5,-12])
        case .silver:
            return Self([6, 49, 128, 208, 251], -100, [0,0,1], .zero, [2,1,0],
                        red: [0,0,3], orange: [0,0,12], green: [0,0,2], blue: [0,0,-14])
        case .warmFilm:
            return Self([21, 61, 136, 198, 236], -10, [2, 5, 8], [8, 1, -6], [13, 3, -10],
                        red: [4,10,2], orange: [-4,-3,6], yellow: [-15,-11,6], green: [-15,-22,-3], blue: [-12,-5,-8])
        case .cyanFilm:
            return Self([14, 62, 132, 193, 245], -9, [-10, 7, 12], [-5, 5, 1], [7, 3, -6],
                        red: [6,10,-2], orange: [0,7,7], yellow: [1,-8,3], green: [11,-19,-8], cyan: [-6,6,-3], blue: [-12,-7,1])
        case .rose:
            return Self([15, 60, 135, 193, 242], -14, [5, -1, 6], [10, 0, -3], [9, 2, -5],
                        red: [-7,12,5], orange: [-5,-5,7], yellow: [-14,-14,4], green: [12,-24,-8], blue: [13,-21,-3])
        default: return nil
        }
    }

    // 用连续曲线插值减少天空、肤色等渐变区域的折痕。
    private func tone(_ y: Float) -> Float {
        let f = y * 4
        let i = min(3, max(0, Int(f)))
        let t = f - Float(i)
        let a = levels[i], b = levels[i + 1]
        let ma = i == 0 ? b - a : 0.5 * (b - levels[i - 1])
        let mb = i == 3 ? b - a : 0.5 * (levels[i + 2] - a)
        return a + t * (ma + t * (3 * (b - a) - 2 * ma - mb + t * (ma + mb - 2 * (b - a))))
    }

    private static let luminance = RGB(0.2126, 0.7152, 0.0722)

    private func color(_ input: RGB) -> RGB {
        let y = simd_dot(input, Self.luminance)
        let high = max(input.x, input.y, input.z), low = min(input.x, input.y, input.z)
        let delta = high - low
        var tint = shadows * ((1 - y) * (1 - y)) + lights * (y * y)
        tint += mids * (2 * (1 - y) * y)
        var lightness = tone(y)
        var component = RGB.zero
        if delta > 0.0001 {
            // 环形色相在红色处连续。低饱和区域适当收敛，避免中性灰被染色。
            var hue: Float
            if high == input.x { hue = (input.y - input.z) / delta }
            else if high == input.y { hue = 2 + (input.z - input.x) / delta }
            else { hue = 4 + (input.x - input.y) / delta }
            if hue < 0 { hue += 6 }
            // 节点位于红、橙、黄、绿、青、蓝、紫、洋红。
            let lane: Float
            if hue < 1 { lane = hue * 2 }
            else if hue < 4 { lane = hue + 1 }
            else { lane = 5 + (hue - 4) * 1.5 }
            let index = min(7, Int(lane))
            let mix = lane - Float(index)
            let range = bands[index] + (bands[index + 1] - bands[index]) * mix
            let weight = min(1, delta * 5.5)
            lightness += range.z * weight / 255
            var adjusted = hue + range.x / 60
            if adjusted < 0 { adjusted += 6 }
            if adjusted >= 6 { adjusted -= 6 }
            let x = 1 - abs(adjusted.truncatingRemainder(dividingBy: 2) - 1)
            let hueColor: RGB
            switch Int(adjusted) {
            case 0: hueColor = [1, x, 0]
            case 1: hueColor = [x, 1, 0]
            case 2: hueColor = [0, 1, x]
            case 3: hueColor = [0, x, 1]
            case 4: hueColor = [x, 0, 1]
            default: hueColor = [1, 0, x]
            }
            component = (hueColor - simd_dot(hueColor, Self.luminance)) * (max(0, chroma + range.y / 100) * delta)
        }
        let floor: RGB = .zero
        let ceil = RGB(repeating: 1)
        let base = simd_clamp(tint + lightness, floor, ceil)
        // 离色域边缘太近时按相同比例收回色差，避免亮部出现单通道硬断层。
        var amount: Float = 1
        for i in 0..<3 {
            if component[i] > 0.0001 { amount = min(amount, (1 - base[i]) / component[i]) }
            else if component[i] < -0.0001 { amount = min(amount, -base[i] / component[i]) }
        }
        return simd_clamp(base + component * amount, floor, ceil)
    }

    private static let size = 33
    private static let cache: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.totalCostLimit = 14 * 1024 * 1024
        return cache
    }()

    // 每个样式只生成一次三维查找表，滤镜强度的连续变化交给 Core Image 混合。
    private func table(for film: Film) -> Data {
        let key = film.rawValue as NSString
        if let data = Self.cache.object(forKey: key) { return data as Data }
        let n = Self.size
        var samples = [SIMD4<Float>]()
        samples.reserveCapacity(n * n * n)
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n {
                    let rgb = color(RGB(Float(r), Float(g), Float(b)) / Float(n - 1))
                    samples.append(SIMD4<Float>(rgb, 1))
                }
            }
        }
        let data = samples.withUnsafeBytes { Data($0) }
        Self.cache.setObject(data as NSData, forKey: key, cost: data.count)
        return data
    }

    func apply(_ film: Film, to source: CIImage) -> CIImage {
        // 调色表的坐标为显示空间的 sRGB，Core Image 的工作空间为线性 RGB。
        source.applyingFilter("CILinearToSRGBToneCurve")
            .applyingFilter("CIColorCube", parameters: ["inputCubeDimension": Self.size, "inputCubeData": table(for: film)])
            .applyingFilter("CISRGBToneCurveToLinear")
    }
}
