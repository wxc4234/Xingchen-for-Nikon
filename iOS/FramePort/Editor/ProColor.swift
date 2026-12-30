import CoreImage
import Foundation

enum StudioTool: String, Identifiable, CaseIterable {
    case color = "专业", local = "局部", perspective = "透视校正"
    var id: String { rawValue }
}

struct ProColor: Equatable, Codable, Sendable {
    static let names = ["红", "橙", "黄", "绿", "青", "蓝", "紫", "洋红"]
    static let anchors = [0.0, 30, 60, 120, 180, 225, 275, 320, 360]
    static let channels = ["总曲线", "红", "绿", "蓝"]
    static let grades = ["阴影", "中间调", "高光"]
    static let count = 48
    static let side = 17
    // 参数顺序两端一致。8 组 HSL，4 组曲线，3 组分级，平衡、去朦胧、黑白场、纹理和肤色开关。
    private var values = Array(repeating: 0, count: count)
    var parameters: [Int] { values }

    init() {}
    init?(parameters: [Int]) {
        self.values = parameters
        guard valid else { return nil }
    }
    var valid: Bool {
        // 先限制原始值，再依据相邻控制点计算曲线范围，防止外部数据造成整数溢出。
        values.count == Self.count && values.allSatisfy { (-100...359).contains($0) } &&
            values.indices.allSatisfy { bounds($0).contains(values[$0]) }
    }
    var isEmpty: Bool {
        (0..<36).allSatisfy { self[$0] == 0 } && [37,39,41,43,44,45,46].allSatisfy { self[$0] == 0 }
    }

    subscript(_ index: Int) -> Int {
        get { values.count == Self.count ? values[index] : 0 }
        set {
            if values.count != Self.count { values = Array(repeating: 0, count: Self.count) }
            let range = bounds(index)
            values[index] = min(range.upperBound, max(range.lowerBound, newValue))
        }
    }

    func bounds(_ index: Int) -> ClosedRange<Int> {
        if (24..<36).contains(index) {
            let anchor = ((index - 24) % 3 + 1) * 25
            let low = anchor == 25 ? 1 : anchor - 25 + self[index - 1] + 1
            let high = anchor == 75 ? 99 : anchor + 25 + self[index + 1] - 1
            return (low - anchor)...(max(low, high) - anchor)
        }
        if (36..<42).contains(index) { return 0...(index % 2 == 0 ? 359 : 100) }
        return index == 47 ? 0...1 : -100...100
    }

    static func hue(_ r: Double, _ g: Double, _ b: Double) -> Double {
        let top = max(r,g,b), diff = top - min(r,g,b)
        guard diff > 0.00001 else { return 0 }
        let sector = top == r ? (g - b) / diff : (top == g ? (b - r) / diff + 2 : (r - g) / diff + 4)
        return (sector < 0 ? sector + 6 : sector) * 60
    }

    private static func band(_ hue: Double) -> Int { (0..<8).first { hue < anchors[$0 + 1] } ?? 7 }

    static func nearest(_ hue: Double) -> Int {
        let i = band(hue)
        return hue - anchors[i] < anchors[i + 1] - hue ? i : (i + 1) % 8
    }

    private func curve(_ x: Double, _ start: Int) -> Double {
        let p = min(1, max(0,x)) * 4
        let i = min(3, Int(p)), f = p - Double(i)
        let a = i == 0 ? 0 : Double(self[start + i - 1]) * 0.01
        let b = i == 3 ? 0 : Double(self[start + i]) * 0.01
        return p * 0.25 + a * (1 - f) + b * f
    }

    private static func hueRGB(_ h: Double) -> SIMD3<Double> {
        let x = h / 60
        func wave(_ k: Double) -> Double {
            min(1, max(0, abs((x + k + 6).truncatingRemainder(dividingBy: 6) - 3) - 1))
        }
        return SIMD3(wave(0), wave(4), wave(2))
    }

    // 将所有全局色彩合成到同一张 sRGB 查找表。空间纹理单独处理，不能烘焙进颜色表。
    func table(after samples: [Float]? = nil, amount: Double = 1) -> [Float] {
        var out = [Float]()
        let n = Self.side
        out.reserveCapacity(n * n * n * 4)
        let useHSL = (0..<24).contains { self[$0] != 0 }
        let wheels = (0..<3).map { index -> SIMD3<Double> in
            let c = Self.hueRGB(Double(self[36 + index * 2]))
            let y = c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722
            return (c - SIMD3(repeating: y)) * (Double(self[37 + index * 2]) * 0.003)
        }
        func clamp(_ x: Double) -> Double { max(0, min(1, x)) }
        let haze = Double(self[43]) * 0.003, black = Double(self[44]) * 0.0016, white = Double(self[45]) * 0.0016
        func at(_ r: Double, _ g: Double, _ b: Double) -> SIMD3<Double> {
            var c = SIMD3(r,g,b)
            let diff = max(r,g,b) - min(r,g,b)
            let hue = Self.hue(r,g,b)
            if useHSL && diff > 0.00001 {
                let i = Self.band(hue), j = (i + 1) % 8
                let t = (hue - Self.anchors[i]) / (Self.anchors[i + 1] - Self.anchors[i])
                let f = t * t * (3 - 2 * t)
                func amount(_ k: Int) -> Double {
                    (Double(self[i*3+k]) * (1-f) + Double(self[j*3+k]) * f) * 0.01
                }
                let l = (max(r,g,b) + min(r,g,b)) / 2
                let s = diff / max(0.00001, 1 - abs(2*l-1))
                let light = clamp(l + amount(2) * min(0.28, diff * 0.7))
                let chroma = clamp(s * (1 + amount(1))) * (1 - abs(2*light-1))
                c = Self.hueRGB(hue + amount(0) * 40) * chroma + SIMD3(repeating: light - chroma/2)
            }
            for k in 0..<3 {
                let v = curve(curve(c[k], 24), 27 + 3*k)
                c[k] = v + black * (1 - v) * (1 - v) + white * v * v + haze * (v - 0.52)
            }
            let y = clamp(0.2126*c.x + 0.7152*c.y + 0.0722*c.z)
            c += (c - SIMD3(repeating: y)) * (haze * 0.35)
            let p = y - Double(self[42]) * 0.0025
            let dark = clamp((0.5 - p) * 2.4), light = clamp((p - 0.5) * 2.4)
            let tint = wheels[0] * dark + wheels[1] * (1 - dark - light) + wheels[2] * light
            let skin = self[47] == 0 ? clamp((39 - abs(hue-26)) / 22) * clamp(diff*8) : 0
            c += tint * (1 - 0.7 * skin) * min(1, 7 * min(y, 1-y))
            return c
        }
        let d = Double(n - 1)
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n {
                    let identity = SIMD3(Double(r)/d,Double(g)/d,Double(b)/d)
                    let input: SIMD3<Double>
                    if let samples {
                        let i = out.count
                        input = SIMD3(Double(samples[i]),Double(samples[i+1]),Double(samples[i+2]))
                    } else { input = identity }
                    let v = at(input.x,input.y,input.z)
                    for k in 0..<3 { out.append(Float(identity[k]*(1-amount) + clamp(v[k])*amount)) }
                    out.append(1)
                }
            }
        }
        return out
    }
}

struct Keystone: Codable, Equatable, Sendable {
    var vertical = 0
    var horizontal = 0

    func correct(_ image: CIImage) -> CIImage {
        guard vertical != 0 || horizontal != 0 else { return image }
        let e = image.extent
        let x = CGFloat(max(-100,min(100,vertical))) * 0.0025
        let y = CGFloat(max(-100,min(100,horizontal))) * 0.0025
        func point(_ u: CGFloat, _ v: CGFloat) -> CIVector {
            CIVector(x: e.minX + u * e.width, y: e.maxY - v * e.height)
        }
        let mapped = image.applyingFilter("CIPerspectiveCorrection", parameters: [
            "inputTopLeft": point(max(0,x),max(0,y)), "inputTopRight": point(1-max(0,x),max(0,-y)),
            "inputBottomLeft": point(max(0,-x),1-max(0,y)), "inputBottomRight": point(1-max(0,-x),1-max(0,-y))
        ])
        let box = mapped.extent
        guard box.width > 0 && box.height > 0 else { return image }
        let sx = e.width / box.width, sy = e.height / box.height
        return mapped.transformed(by: CGAffineTransform(a: sx,b: 0,c: 0,d: sy,
            tx: e.minX-box.minX*sx,ty: e.minY-box.minY*sy)).cropped(to: e)
    }
}
