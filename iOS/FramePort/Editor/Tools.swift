import SwiftUI

enum Tone: String, CaseIterable {
    case exposure = "曝光", brilliance = "亮度", contrast = "对比度", highlights = "高光", shadows = "阴影"
    case saturation = "饱和度", vibrance = "自然饱和", warmth = "色温", tint = "色调"
    case sharpness = "锐化", noise = "降噪", vignette = "暗角", grain = "颗粒"
    var path: WritableKeyPath<Grade, Double> {
        switch self {
        case .exposure: \.exposure
        case .brilliance: \.brilliance
        case .contrast: \.contrast
        case .highlights: \.highlights
        case .shadows: \.shadows
        case .saturation: \.saturation
        case .vibrance: \.vibrance
        case .warmth: \.warmth
        case .tint: \.tint
        case .sharpness: \.sharpness
        case .noise: \.noise
        case .vignette: \.vignette
        case .grain: \.grain
        }
    }
    var range: ClosedRange<Double> {
        switch self {
        case .exposure: -3...3
        case .noise, .grain, .vignette, .sharpness: 0...1
        case .highlights: -1...0
        case .contrast: -0.7...0.7
        default: -1...1
        }
    }
}

struct StyleThumb: View {
    let shot: Shot
    let recipe: Recipe
    let title: String
    let active: Bool
    var compact = false
    @State private var image: UIImage?
    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Color.panel
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                else { Image(systemName: "photo").foregroundStyle(Color.subtle) }
            }.frame(width: 67, height: compact ? 57 : 67).clipped().clipShape(.rect(cornerRadius: 11))
                .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(active ? Color.gold : .clear, lineWidth: 2.5) }
            Text(title).font(.caption).lineLimit(1).foregroundStyle(active ? Color.gold : .white).frame(width: 68)
        }
        .task(id: recipe) {
            do {
                let result = try await RenderEngine.shared.render(shot, recipe, limit: 216)
                try Task.checkCancellation()
                image = result
            } catch { }
        }
    }
}

struct RawControls: View {
    @Binding var recipe: Recipe
    let shot: Shot
    let grouping: (Bool) -> Void
    let change: ((inout Recipe) -> Void) -> Void
    @State private var option = "曝光"
    private var options: [String] {
        var items = ["曝光", "白平衡", "增强"]
        if shot.profile?.noise == true { items.append("降噪") }
        if shot.profile?.optics == true { items.append("镜头校正") }
        if shot.profile?.recovery == true { items.append("高光恢复") }
        return items
    }

    var body: some View {
        VStack(spacing: 10) {
            if shot.ext == "nef" {
                Picker("色彩来源", selection: Binding(get: { recipe.raw.cameraPreview == true }, set: { use in
                    change { $0.raw.cameraPreview = use ? true : nil }
                })) {
                    Text("RAW 显影").tag(false)
                    Text("机内色彩").tag(true)
                }.pickerStyle(.segmented).padding(.horizontal, 16)
            }
            if recipe.raw.cameraPreview == true {
                Text("使用 NEF 内嵌的机内预览，可继续调色和加水印。\n预览尺寸和颜色取决于拍摄时的相机设置。")
                    .font(.caption).foregroundStyle(Color.subtle).lineSpacing(4).multilineTextAlignment(.center)
                Link("前往尼康云创挑选机身配方 ↗", destination: URL(string: "https://imagingcloud.nikon.com.cn/")!)
                    .font(.subheadline)
            } else { development }
        }
    }

    private var development: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(options, id: \.self) { item in
                        Button { option = item } label: { Tag(text: item, active: item == option) }
                    }
                }.padding(.horizontal, 15)
            }
            Group {
                switch option {
                case "白平衡":
                    HStack {
                        Button("原机") { change { $0.raw.temperature = 0 } }
                        Slider(value: Binding(get: { recipe.raw.temperature == 0 ? 5500 : recipe.raw.temperature },
                                              set: { recipe.raw.temperature = $0 }), in: 2000...10500, step: 50, onEditingChanged: grouping)
                        Text(recipe.raw.temperature == 0 ? "As Shot" : "\(Int(recipe.raw.temperature)) K").font(.footnote.monospacedDigit())
                    }
                case "镜头校正": Toggle("校正镜头畸变", isOn: Binding(get: { recipe.raw.optics }, set: { v in change { $0.raw.optics = v } }))
                case "高光恢复": Toggle("显影时尝试恢复高光", isOn: Binding(get: { recipe.raw.recover }, set: { v in change { $0.raw.recover = v } }))
                case "增强": slider($recipe.raw.boost, range: -1...1)
                case "降噪": slider($recipe.raw.noise, range: 0...1)
                default: slider($recipe.raw.ev, range: -4...4)
                }
            }.padding(.horizontal, 17).font(.subheadline)
            if shot.ext != "nef" {
                Text("直接调整 RAW 显影参数，保留原片").font(.caption).foregroundStyle(Color.subtle)
            }
        }
    }

    private func slider(_ value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack {
            Text(option)
            Slider(value: value, in: range, step: 0.05, onEditingChanged: grouping).accessibilityLabel("RAW " + option)
            Text(String(format: "%+.2f", value.wrappedValue)).font(.footnote.monospacedDigit()).frame(width: 51)
        }
    }
}

struct PhotoInfo: View {
    let shot: Shot
    @Binding var stars: Int
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text("评级")
                        Spacer()
                        ForEach(1...5, id: \.self) { i in
                            Button { stars = stars == i ? 0 : i } label: {
                                Image(systemName: stars >= i ? "star.fill" : "star").frame(width: 30, height: 36)
                            }.buttonStyle(.borderless).accessibilityLabel("\(i) 星")
                        }
                    }
                }
                Section("文件") {
                    LabeledContent("名称", value: shot.name)
                    LabeledContent("来源", value: shot.origin.rawValue)
                    LabeledContent("尺寸", value: "\(shot.width) × \(shot.height)")
                    LabeledContent("大小", value: shot.sizeLabel)
                    if let profile = shot.profile { LabeledContent("RAW", value: profile.mode.rawValue) }
                }
                Section("拍摄信息") {
                    if shot.recipe.raw.cameraPreview == true { LabeledContent("色彩来源", value: "NEF 机内预览") }
                    if let date = shot.date { LabeledContent("拍摄时间", value: date.formatted()) }
                    if !shot.model.isEmpty { LabeledContent("相机", value: shot.model) }
                    if !shot.lens.isEmpty { LabeledContent("镜头", value: shot.lens) }
                    if !shot.settings.isEmpty { Text(shot.settings).font(.footnote.monospacedDigit()) }
                    if shot.date == nil && shot.model.isEmpty && shot.settings.isEmpty { Text("文件中没有拍摄参数").smallCaption() }
                }
            }
            .navigationTitle("照片信息").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }
    }
}

struct ZoomView: View {
    let shot: Shot
    @State private var detailed: UIImage?
    let image: UIImage
    let original: UIImage?
    @Environment(\.dismiss) private var dismiss
    @State private var zoom = 1.0
    @State private var offset = CGSize.zero
    @State private var start = CGSize.zero
    @State private var base = 1.0
    @State private var comparing = false
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black.ignoresSafeArea()
                Image(uiImage: (comparing ? original : detailed) ?? image)
                    .resizable().scaledToFit().scaleEffect(zoom).offset(offset)
                    .gesture(MagnifyGesture().onChanged { v in
                        zoom = min(6, max(1, base * v.magnification))
                    }.onEnded { _ in base = zoom; if zoom == 1 { reset() } })
                    .simultaneousGesture(DragGesture().onChanged { value in
                        let x = proxy.size.width * (zoom - 1) / 2
                        let y = proxy.size.height * (zoom - 1) / 2
                        offset = CGSize(width: max(-x, min(x, start.width + value.translation.width)),
                                        height: max(-y, min(y, start.height + value.translation.height)))
                    }.onEnded { _ in start = offset })
                    .onTapGesture(count: 2) {
                        if zoom > 1 { reset() } else { zoom = 2.5; base = zoom }
                    }
                VStack {
                    HStack {
                        RoundButton(symbol: "xmark", label: "关闭预览") { dismiss() }
                        Spacer()
                        if let detailed {
                            Text("\(Int(detailed.size.width)) × \(Int(detailed.size.height))").font(.caption.monospacedDigit())
                        }
                        Spacer()
                        if original != nil {
                            Text("按住看原图").font(.subheadline).padding(12).background(.ultraThinMaterial, in: Capsule())
                                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in comparing = true }.onEnded { _ in comparing = false })
                        }
                    }.padding()
                    Spacer()
                }
            }
        }
        .modifier(EditorSafeViewport())
        .background(Color.black.ignoresSafeArea())
        .task {
            // 先显示编辑预览，按需加载高分辨率画面供放大检查对焦，离开时随页面释放。
            detailed = try? await RenderEngine.shared.render(shot, shot.recipe, limit: 6144)
        }
    }
    private func reset() { zoom = 1; base = 1; start = .zero; offset = .zero }
}

struct Histogram: View {
    let image: UIImage
    @State private var buckets = [Int]()
    var body: some View {
        Canvas { ctx, size in
            guard let highest = buckets.max(), highest > 0 else { return }
            var bars = Path()
            for (i, n) in buckets.enumerated() {
                let height = size.height * sqrt(Double(n) / Double(highest))
                let width = size.width / Double(buckets.count)
                bars.addRect(CGRect(x: Double(i) * width, y: size.height - height, width: width, height: height))
            }
            ctx.fill(bars, with: .color(.white.opacity(0.9)))
        }.frame(width: 118, height: 48).padding(6).background(.black.opacity(0.5), in: .rect(cornerRadius: 8))
            .task(id: image) {
                guard let cg = image.cgImage else { return }
                var pixels = [UInt8](repeating: 0, count: 128 * 128)
                pixels.withUnsafeMutableBytes { raw in
                    let c = CGContext(data: raw.baseAddress, width: 128, height: 128, bitsPerComponent: 8,
                                      bytesPerRow: 128, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
                    c?.draw(cg, in: CGRect(x: 0, y: 0, width: 128, height: 128))
                }
                var bins = [Int](repeating: 0, count: 64)
                for pixel in pixels { bins[Int(pixel) / 4] += 1 }
                buckets = bins
            }
    }
}
