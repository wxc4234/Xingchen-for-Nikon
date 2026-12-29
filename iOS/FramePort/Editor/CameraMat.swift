import UIKit
import CoreImage

extension MarkInk {
    var uiColor: UIColor {
        let rgb: Int
        switch self {
        case .snow: return .white
        case .warm: rgb = 0xFFEAC3
        case .yellow: rgb = 0xFFDA3F
        case .orange: rgb = 0xFFA269
        case .peach: rgb = 0xFFCBDF
        case .ice: rgb = 0xB5EBFF
        }
        return UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                       blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

extension MarkFont {
    func face(size: CGFloat, model: Bool) -> UIFont {
        let name = self == .summer && !model ? "Kalam-Regular" : postScriptName
        guard let name, let face = UIFont(name: name, size: size) else {
            return .systemFont(ofSize: size, weight: model ? .semibold : .medium)
        }
        // 按实际大写高度校准字身。不同字体共用相同的基线，缩放时不挤压图片。
        return face.withSize(size * (model ? 0.73 : 0.72) * size / max(1, face.capHeight))
    }

    var tracking: CGFloat {
        switch self {
        case .classic: 0.012
        case .film: -0.018
        case .pixel, .speed: 0.050
        case .orbit: 0.022
        default: 0
        }
    }
}

// 所有间距由主图宽度推导。换成横幅时只扩展背景，不从主图中再裁掉人物。
struct MarkLayout {
    let canvas: CGSize
    let photo: CGRect
    let unit: CGFloat

    init(source: CGSize, shape: MarkCanvas, limit: Int) {
        let base = min(source.width, source.height * 1.30)
        let padded = CGSize(width: source.width + 0.20 * base, height: source.height + 0.30 * base)
        // 相反方向的宽高比会把背景放大数倍。限制成片缓冲区，防止批量导出时耗尽内存。
        let bound = CGFloat(limit > 0 ? min(limit, 8192) : 8192)
        let pixels: CGFloat = 40_000_000
        if let ratio = shape.ratio {
            let a = CGFloat(ratio.0), b = CGFloat(ratio.1)
            let k = max(1, floor(min(max(padded.width / a, padded.height / b), bound / max(a, b), sqrt(pixels / (a * b)))))
            canvas = CGSize(width: k * a, height: k * b)
        } else {
            let k = min(1, bound / max(padded.width, padded.height), sqrt(pixels / (padded.width * padded.height)))
            canvas = CGSize(width: max(1, (padded.width * k).rounded()), height: max(1, (padded.height * k).rounded()))
        }
        let scale = min(1, canvas.width / padded.width, canvas.height / padded.height)
        unit = base * scale
        let w = (source.width * scale).rounded(), h = (source.height * scale).rounded()
        photo = CGRect(x: ((canvas.width - w) / 2).rounded(), y: ((canvas.height - h - unit * 0.10) / 2).rounded(),
                       width: w, height: h)
    }
}

enum CameraMat {
    static func draw(_ image: UIImage, fields: CaptureFields, mark: CameraMark, context: CIContext, limit: Int,
                     photo: Shot, recipe: Recipe) throws -> UIImage {
        let layout = MarkLayout(source: image.size, shape: mark.canvas, limit: limit)
        let rect = layout.photo, u = layout.unit
        let frame = CGRect(origin: .zero, size: layout.canvas)
        let background = try backdrop(image, canvas: layout.canvas, amount: mark.blur, context: context)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: layout.canvas, format: format).image { renderer in
            let c = renderer.cgContext
            UIColor.black.setFill()
            renderer.fill(frame)
            c.interpolationQuality = .high
            background.draw(in: frame, blendMode: .normal, alpha: 0.81)
            // 亮天空或雪景下，用下缘局部暗化保证白色参数可读。
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.31).cgColor] as CFArray,
                                         locations: [0, 1]) {
                c.drawLinearGradient(gradient, start: CGPoint(x: 0, y: rect.maxY - u * 0.08),
                                     end: CGPoint(x: 0, y: rect.maxY + u * 0.14), options: .drawsAfterEndLocation)
            }
            let path = UIBezierPath(roundedRect: rect, cornerRadius: u * 0.031)
            c.saveGState()
            c.setShadow(offset: CGSize(width: 0, height: u * 0.013), blur: u * 0.072,
                        color: UIColor.black.withAlphaComponent(0.56).cgColor)
            UIColor.black.setFill()
            path.fill()
            c.restoreGState()
            c.saveGState()
            path.addClip()
            image.draw(in: rect)
            Mat.signature(photo: photo, recipe: recipe, rect: rect)
            c.restoreGState()
            c.setShadow(offset: CGSize(width: 0, height: u * 0.0014), blur: u * 0.007,
                        color: UIColor.black.withAlphaComponent(0.30).cgColor)
            drawCaption(fields, mark: mark, at: rect, unit: u)
        }
    }

    // 先将已经显影、裁切和调色的照片等比铺满低分辨率画布，再模糊，避免额外解码一次 NEF。
    private static func backdrop(_ image: UIImage, canvas: CGSize, amount: Double, context: CIContext) throws -> UIImage {
        guard let input = image.cgImage else { throw Note("无法生成水印背景。") }
        let k = min(1, 480 / max(canvas.width, canvas.height))
        let box = CGRect(x: 0, y: 0, width: max(1, (canvas.width * k).rounded()), height: max(1, (canvas.height * k).rounded()))
        let scale = max(box.width / image.size.width, box.height / image.size.height) * 1.08
        let source = CIImage(cgImage: input)
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: (box.width - image.size.width * scale) * 0.5,
                                               y: (box.height - image.size.height * scale) * 0.5))
        let radius = min(box.width, box.height) * (0.025 + 0.12 * min(1, max(0, amount)))
        let soft = source.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: box)
        guard let result = context.createCGImage(soft, from: box) else { throw Note("无法生成水印背景。") }
        return UIImage(cgImage: result)
    }

    // 对齐字母的大写高度，避免斜体字标、Z 和型号数字看起来上下跳动。
    static func drawCaption(_ fields: CaptureFields, mark: CameraMark, at rect: CGRect, unit base: CGFloat) {
        let u = base * mark.scale
        let font = mark.font
        let ink = mark.color.uiColor
        let two = !fields.camera.isEmpty && !fields.line.isEmpty
        let center = rect.midX
        let anchor = rect.maxY + base * 0.095
        if !fields.camera.isEmpty {
            let model = fields.isNikon ? fields.nikonModel : fields.camera
            let hasZ = fields.isNikon && model.hasPrefix("Z ")
            let tail = hasZ ? String(model.dropFirst(2)) : model
            let baseline = anchor + u * (two ? -0.012 : 0.013)
            let text = line(tail, face: font.face(size: u * 0.048, model: true), ink: ink,
                            spacing: font == .classic ? -0.017 : font.tracking)
            let cap = u * 0.035
            let word = fields.isNikon ? cap * 3.38 : 0
            let z = hasZ ? cap * 0.92 : 0
            let gap = cap * 0.40
            let width = word + (hasZ ? gap + z : 0) + (fields.isNikon && !tail.isEmpty ? gap : 0) + text.size().width
            let scale = min(1, rect.width * 0.92 / max(1, width))
            let c = UIGraphicsGetCurrentContext()!
            c.saveGState()
            c.translateBy(x: center - width * scale / 2, y: baseline)
            c.scaleBy(x: scale, y: scale)
            var x: CGFloat = 0
            if fields.isNikon {
                wordmark(in: CGRect(x: x, y: -cap, width: word, height: cap), ink: ink)
                x += word + gap
                if hasZ {
                    drawZ(in: CGRect(x: x, y: -cap, width: z, height: cap), ink: ink)
                    x += z + gap
                }
            }
            drawBaseline(text, x: x, y: 0)
            c.restoreGState()
        }
        if !fields.line.isEmpty {
            let text = line(fields.line, face: font.face(size: u * 0.040, model: false),
                            ink: ink, spacing: font.tracking)
            let width = text.size().width
            let scale = min(1, rect.width * 0.94 / max(1, width))
            let c = UIGraphicsGetCurrentContext()!
            c.saveGState()
            c.translateBy(x: center - width * scale / 2, y: anchor + u * (two ? 0.045 : 0.011))
            c.scaleBy(x: scale, y: scale)
            drawBaseline(text, x: 0, y: 0)
            c.restoreGState()
        }
    }

    private static func line(_ value: String, face: UIFont, ink: UIColor, spacing: CGFloat) -> NSAttributedString {
        NSAttributedString(string: value, attributes: [
            .font: face, .foregroundColor: ink, .kern: face.pointSize * spacing
        ])
    }

    static func sample(_ fields: CaptureFields, mark: CameraMark, width: CGFloat = 1080) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: width, height: width * 0.19)
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            drawCaption(fields, mark: mark, at: CGRect(x: 0, y: 0, width: width, height: 0), unit: width)
        }
    }

    private static func drawBaseline(_ text: NSAttributedString, x: CGFloat, y: CGFloat) {
        guard text.length > 0, let font = text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont else { return }
        text.draw(at: CGPoint(x: x, y: y - font.ascender))
    }

    // 使用独立的斜体白字和双线 Z，放大输出时仍由 Core Graphics 绘制清晰边缘。
    private static func wordmark(in rect: CGRect, ink: UIColor) {
        let c = UIGraphicsGetCurrentContext()!
        let font = UIFont(name: "AvenirNext-HeavyItalic", size: 100) ?? UIFont.boldSystemFont(ofSize: 100)
        let label = NSAttributedString(string: "Nikon", attributes: [
            .font: font, .foregroundColor: ink, .kern: -3.5
        ])
        c.saveGState()
        c.translateBy(x: rect.minX, y: rect.maxY)
        c.scaleBy(x: rect.width / label.size().width, y: 0.94 * rect.height / font.capHeight)
        drawBaseline(label, x: 0, y: 0)
        c.restoreGState()
    }

    private static func drawZ(in rect: CGRect, ink: UIColor) {
        let c = UIGraphicsGetCurrentContext()!
        c.saveGState()
        c.translateBy(x: rect.minX, y: rect.minY)
        c.scaleBy(x: rect.width, y: rect.height)
        c.setStrokeColor(ink.cgColor)
        c.setLineWidth(0.066)
        c.setLineJoin(.miter)
        c.move(to: CGPoint(x: 0.08, y: 0.045))
        c.addLine(to: CGPoint(x: 0.93, y: 0.045))
        c.addLine(to: CGPoint(x: 0.33, y: 0.82))
        c.addLine(to: CGPoint(x: 0.99, y: 0.82))
        c.move(to: CGPoint(x: 0.98, y: 0.955))
        c.addLine(to: CGPoint(x: 0.06, y: 0.955))
        c.addLine(to: CGPoint(x: 0.66, y: 0.18))
        c.addLine(to: CGPoint(x: 0, y: 0.18))
        c.strokePath()
        c.restoreGState()
    }
}
