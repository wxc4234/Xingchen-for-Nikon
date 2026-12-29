import SwiftUI

// 选框使用校正、旋转和镜像之后的图像坐标。与屏幕大小、缩略图分辨率无关。
struct CropWindow: Codable, Equatable {
    var x: CGFloat
    var y: CGFloat
    var width: CGFloat
    var height: CGFloat

    init(_ rect: CGRect, in size: CGSize) {
        x = rect.minX / max(1, size.width)
        y = rect.minY / max(1, size.height)
        width = rect.width / max(1, size.width)
        height = rect.height / max(1, size.height)
    }

    func rect(in size: CGSize) -> CGRect {
        CGRect(x: x * size.width, y: y * size.height, width: width * size.width, height: height * size.height)
    }
}

extension Framing {
    var activeRatio: Ratio {
        ratio == .original && window == nil && zoom == 1 ? .free : ratio
    }

    func aspect(in size: CGSize) -> CGFloat? {
        if activeRatio == .free { return nil }
        return activeRatio.aspect ?? (size.width / max(size.height, 1))
    }

    func selection(in size: CGSize) -> CGRect {
        let w = max(1, size.width), h = max(1, size.height)
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)
        if let window {
            let area = window.rect(in: bounds.size).intersection(bounds)
            guard !area.isEmpty else { return bounds }
            if let aspect = aspect(in: size) { return area.inscribed(aspect: aspect) }
            return area
        }
        // 上一版以放大倍数和偏移比例存储，仍能还原原来的选区。
        let fit = bounds.inscribed(aspect: ratio.aspect ?? w / h)
        let width = fit.width / max(1, zoom), height = fit.height / max(1, zoom)
        return CGRect(x: (w - width) * x, y: (h - height) * y, width: width, height: height)
    }

    mutating func setRatio(_ next: Ratio, source: CGSize) {
        let old = selection(in: source)
        ratio = next
        x = 0.5
        y = 0.5
        zoom = 1
        if next == .free {
            window = CropWindow(old, in: source)
        } else {
            let area = CGRect(origin: .zero, size: source)
            let box = area.inscribed(aspect: next.aspect ?? source.width / max(source.height, 1))
            let centered = box.offsetBy(dx: old.midX - box.midX, dy: old.midY - box.midY)
            window = CropWindow(centered.constrained(to: source), in: source)
        }
    }

    mutating func rotateClockwise() {
        turns = (turns + (mirror ? 3 : 1)) % 4
        if var v = window {
            (v.x, v.y, v.width, v.height) = (1 - v.y - v.height, v.x, v.height, v.width)
            window = v
        }
        (x, y) = (1 - y, x)
        switch ratio {
        case .verticalPrint: ratio = .print
        case .print: ratio = .verticalPrint
        case .story: ratio = .wide
        case .wide: ratio = .story
        case .square, .free, .original: break
        case .portrait, .post, .cinema: if window != nil { ratio = .free }
        }
    }

    mutating func flip() {
        mirror.toggle()
        x = 1 - x
        if let box = window { window?.x = 1 - box.x - box.width }
    }
}

private extension CGRect {
    func inscribed(aspect: CGFloat) -> CGRect {
        let w = min(width, height * aspect)
        let h = min(height, width / aspect)
        return CGRect(x: midX - w / 2, y: midY - h / 2, width: w, height: h)
    }

    func constrained(to size: CGSize) -> CGRect {
        CGRect(x: min(max(0, minX), max(0, size.width - width)), y: min(max(0, minY), max(0, size.height - height)),
               width: min(size.width, width), height: min(size.height, height))
    }
}

// -1、0、1 分别表示拖动小坐标边、不改变这条边、拖动大坐标边。两轴为零时移动整块。
struct CropDrag {
    let start: CGRect
    let horizontal: CGFloat
    let vertical: CGFloat

    init(_ point: CGPoint, box: CGRect) {
        start = box
        let hitX = min(25, box.width * 0.32), hitY = min(25, box.height * 0.32)
        horizontal = abs(point.x - box.minX) <= hitX ? -1 : abs(point.x - box.maxX) <= hitX ? 1 : 0
        vertical = abs(point.y - box.minY) <= hitY ? -1 : abs(point.y - box.maxY) <= hitY ? 1 : 0
    }

    func updated(by delta: CGSize, in size: CGSize, ratio: CGFloat?) -> CGRect {
        let dx = horizontal, dy = vertical
        if dx == 0 && dy == 0 {
            return start.offsetBy(dx: delta.width, dy: delta.height).constrained(to: size)
        }
        let ax = start.midX - start.width * dx / 2
        let ay = start.midY - start.height * dy / 2
        func space(_ anchor: CGFloat, _ direction: CGFloat, _ length: CGFloat) -> CGFloat {
            if direction < 0 { return anchor }
            if direction > 0 { return length - anchor }
            return 2 * min(anchor, length - anchor)
        }
        let maxW = space(ax, dx, size.width), maxH = space(ay, dy, size.height)
        let lower = max(18, min(52, min(size.width, size.height) * 0.16))
        var w = start.width + dx * delta.width, h = start.height + dy * delta.height
        if let aspect = ratio {
            if dx == 0 { w = h * aspect }
            else if dy != 0 {
                // 把手指位移投影到比例线，保持对角固定，避免斜向拖动时宽高来回跳。
                w = (w * aspect + h) * aspect / (aspect * aspect + 1)
            }
            w = min(max(w, lower, lower * aspect), maxW, maxH * aspect)
            h = w / aspect
        } else {
            if dx != 0 { w = min(maxW, max(lower, w)) }
            if dy != 0 { h = min(maxH, max(lower, h)) }
        }
        return CGRect(x: ax + (dx - 1) * w / 2, y: ay + (dy - 1) * h / 2, width: w, height: h)
            .constrained(to: size)
    }
}

struct CropOverlay: View {
    @Binding var crop: Framing
    let group: (Bool) -> Void
    @State private var drag: CropDrag?
    private let padding: CGFloat = 13

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let rect = crop.selection(in: size)
            ZStack {
                Canvas { ctx, _ in
                    ctx.translateBy(x: 4, y: 4)
                    var shade = Path(CGRect(origin: .zero, size: size))
                    shade.addRect(rect)
                    ctx.fill(shade, with: .color(.black.opacity(0.62)), style: FillStyle(eoFill: true))
                    var grid = Path()
                    for t in [CGFloat(1) / 3, CGFloat(2) / 3] {
                        let x = rect.minX + t * rect.width, y = rect.minY + t * rect.height
                        grid.move(to: CGPoint(x: x, y: rect.minY))
                        grid.addLine(to: CGPoint(x: x, y: rect.maxY))
                        grid.move(to: CGPoint(x: rect.minX, y: y))
                        grid.addLine(to: CGPoint(x: rect.maxX, y: y))
                    }
                    ctx.stroke(grid, with: .color(.white.opacity(0.60)), lineWidth: 0.65)
                    ctx.stroke(Path(rect), with: .color(.white), lineWidth: 1.1)
                    var grips = Path()
                    let edge = min(rect.width * 0.2, rect.height * 0.2, 19)
                    for x in [rect.minX, rect.maxX] {
                        for y in [rect.minY, rect.maxY] {
                            grips.move(to: CGPoint(x: x, y: y + (y == rect.minY ? edge : -edge)))
                            grips.addLine(to: CGPoint(x: x, y: y))
                            grips.addLine(to: CGPoint(x: x + (x == rect.minX ? edge : -edge), y: y))
                        }
                        grips.move(to: CGPoint(x: x, y: rect.midY - edge * 0.48))
                        grips.addLine(to: CGPoint(x: x, y: rect.midY + edge * 0.48))
                    }
                    for y in [rect.minY, rect.maxY] {
                        grips.move(to: CGPoint(x: rect.midX - edge * 0.48, y: y))
                        grips.addLine(to: CGPoint(x: rect.midX + edge * 0.48, y: y))
                    }
                    ctx.stroke(grips, with: .color(.black.opacity(0.43)), lineWidth: 5)
                    ctx.stroke(grips, with: .color(drag == nil ? .white : .gold),
                               style: StrokeStyle(lineWidth: 3.6, lineCap: .round, lineJoin: .round))
                }
                .frame(width: size.width + 8, height: size.height + 8)
                Color.clear.frame(width: size.width + padding * 2, height: size.height + padding * 2)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 1).onChanged { value in
                        if drag == nil {
                            let point = CGPoint(x: value.startLocation.x - padding, y: value.startLocation.y - padding)
                            guard rect.insetBy(dx: -padding, dy: -padding).contains(point) else { return }
                            group(true)
                            drag = CropDrag(point, box: rect)
                        }
                        guard let drag else { return }
                        let moved = drag.updated(by: value.translation, in: size, ratio: crop.aspect(in: size))
                        let mode = crop.activeRatio
                        crop.ratio = mode
                        crop.window = CropWindow(moved, in: size)
                        crop.zoom = 1
                        crop.x = 0.5
                        crop.y = 0.5
                    }.onEnded { _ in
                        if drag != nil { drag = nil; group(false) }
                    })
            }
            .frame(width: size.width, height: size.height)
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("crop-window")
            .accessibilityLabel("裁切范围")
            .accessibilityValue("\(Int(100 * rect.minX / max(1, size.width))),\(Int(100 * rect.minY / max(1, size.height))),\(Int(100 * rect.width / max(1, size.width))),\(Int(100 * rect.height / max(1, size.height)))")
        }
    }
}
