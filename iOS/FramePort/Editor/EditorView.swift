import SwiftUI
import UniformTypeIdentifiers
import UIKit

// 相册选择器、全屏预览退场时，系统有时给编辑页整个窗口的高度。
// 用所在窗口的真实安全区与容器做交集，只补足没有被上层预留的空间。
private struct EditorWindowProbe: UIViewRepresentable {
    let update: (EdgeInsets) -> Void

    final class Probe: UIView {
        var report: ((EdgeInsets) -> Void)?
        private var last: EdgeInsets?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            setNeedsLayout()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let window, !bounds.isEmpty else { return }
            let area = convert(bounds, to: window)
            let safe = window.safeAreaInsets
            let top = max(0, safe.top - max(0, area.minY - window.bounds.minY))
            let bottom = max(0, safe.bottom - max(0, window.bounds.maxY - area.maxY))
            let missing = EdgeInsets(top: top, leading: 0, bottom: bottom, trailing: 0)
            guard last != missing else { return }
            last = missing
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil, self.last == missing else { return }
                self.report?(missing)
            }
        }
    }

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        view.report = update
        return view
    }

    func updateUIView(_ view: Probe, context: Context) {
        view.report = update
        view.setNeedsLayout()
    }
}

struct EditorSafeViewport: ViewModifier {
    @State private var missing = EdgeInsets()

    func body(content: Content) -> some View {
        GeometryReader { area in
            content
                .frame(width: area.size.width, height: max(0, area.size.height - missing.top - missing.bottom))
                .padding(missing)
        }
        // 测量未加内边距的外框，内部变化不会反复触发加减边距。
        .background { EditorWindowProbe { missing = $0 }.allowsHitTesting(false) }
    }
}

enum Tool: String, CaseIterable {
    case film = "滤镜", adjust = "调节", raw = "RAW", crop = "裁切", border = "边框", mark = "水印"
    var icon: String {
        switch self {
        case .film: "camera.filters"
        case .adjust: "slider.horizontal.3"
        case .raw: "camera.aperture"
        case .crop: "crop.rotate"
        case .border: "square.inset.filled"
        case .mark: "signature"
        }
    }
}

struct EditorView: View {
    let shot: Shot
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var recipe: Recipe
    @State private var undo: [Recipe] = []
    @State private var redo: [Recipe] = []
    @State private var groupStart: Recipe?
    @State private var tool: Tool
    @State private var filmGroup: FilmGroup
    @State private var comparing = false
    @State private var original: UIImage?
    @StateObject private var renderer = PreviewController()
    private var preview: UIImage? { renderer.image }
    private var failed: String? { renderer.failure }
    @State private var alert: String?
    @State private var showExport = false
    @State private var showSmart = false
    @State private var precision: StudioTool?
    @State private var pickingLUT = false
    @State private var showInfo = false
    @State private var fullPreview = false
    @State private var lookName = ""
    @State private var savingLook = false
    @State private var showReset = false
    @State private var toolValue = Tone.exposure
    @State private var showAutoControls = false
    @State private var showHistogram = false
    @State private var favorite: Bool
    @State private var stars: Int

    init(shot: Shot) {
        self.shot = shot
        _recipe = State(initialValue: shot.recipe)
        _tool = State(initialValue: shot.profile?.mode == .native ? .raw : .film)
        _filmGroup = State(initialValue: shot.recipe.grade.cubeID == nil ? shot.recipe.grade.film.category : .personal)
        _favorite = State(initialValue: shot.favorite)
        _stars = State(initialValue: shot.stars)
    }

    var body: some View {
        VStack(spacing: 0) {
            heading
            imageArea
            photoStatus
            Divider()
            HStack(spacing: 0) {
                ForEach(Tool.allCases.filter { $0 != .raw || shot.profile?.mode == .native }, id: \.self) { item in
                    Button {
                        tool = item
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: item.icon).font(.system(size: 18)).frame(height: 22)
                            Text(item.rawValue).font(.system(size: 12, weight: .medium))
                        }.frame(maxWidth: .infinity, minHeight: 61)
                            .foregroundStyle(tool == item ? Color.gold : Color.subtle)
                            .contentShape(Rectangle())
                    }.accessibilityIdentifier("tool-\(item.rawValue)")
                }
                ForEach([StudioTool.color, .local]) { item in
                    Button { precision = item } label: {
                        VStack(spacing: 6) {
                            Image(systemName: item == .color ? "slider.vertical.3" : "circle.dotted")
                                .font(.system(size: 18)).frame(height: 22)
                            Text(item.rawValue).font(.system(size: 12, weight: .medium))
                        }.frame(maxWidth: .infinity, minHeight: 61)
                            .foregroundStyle((item == .color ? recipe.grade.pro != nil : recipe.local != nil) ? Color.gold : Color.subtle)
                            .contentShape(Rectangle())
                    }.accessibilityIdentifier("tool-\(item.rawValue)")
                }
            }.padding(.horizontal, 8)
            // 开启优化时会从滤镜切到调节。所有工具共用相同高度，让预览保持同一取景范围。
            controls.frame(height: 168)
            HStack(spacing: 8) {
                Button {
                    change {
                        $0.grade.auto.toggle()
                        if $0.grade.auto && $0.grade.autoMix == 0 { $0.grade.autoStrength = nil }
                    }
                    showAutoControls = recipe.grade.auto
                    if showAutoControls { tool = .adjust }
                } label: {
                    Label {
                        Text(recipe.grade.auto ? "已优化" : "一键优化")
                    } icon: {
                        Image(systemName: "wand.and.stars")
                            .opacity(switchingAuto ? 0 : 1)
                            .overlay {
                                if switchingAuto { ProgressView().controlSize(.small).accessibilityHidden(true) }
                            }
                    }
                        .font(.system(size: 14, weight: .medium))
                        .lineLimit(1).minimumScaleFactor(0.78)
                        .foregroundStyle(recipe.grade.auto ? Color.gold : .white)
                        .frame(maxWidth: .infinity, minHeight: 45).background(Color.tile, in: Capsule())
                }.disabled(failed != nil && !recipe.grade.auto)
                Button { showSmart = true } label: {
                    Text("智能出片").font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(recipe.grade.smart == nil ? .white : Color.gold)
                        .frame(maxWidth: .infinity, minHeight: 45).background(Color.tile, in: Capsule())
                }.disabled(failed != nil).accessibilityValue(recipe.grade.smart?.name ?? "未应用")
                Button("保存与分享") {
                    if persist() { showExport = true }
                }.buttonStyle(GoldButton(compact: true)).lineLimit(1).minimumScaleFactor(0.8)
            }.padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 6)
        }
        .modifier(EditorSafeViewport())
        .background(Color.ink.ignoresSafeArea())
        .overlay(alignment: .top) { ToastView().padding(.top, 52) }
        .task {
            original = try? await RenderEngine.shared.render(shot, Recipe(), limit: 1632)
        }
        .onChange(of: PreviewRequest(recipe: recipe, live: livePreview, cropping: tool == .crop), initial: true) { _, request in
            renderer.request(request, for: shot)
        }
        .onDisappear { renderer.stop() }
        .fullScreenCover(item: $precision) { mode in
            PrecisionView(shot: workingCopy, mode: mode) { updated in
                change { $0 = updated }
            }
        }
        .fullScreenCover(isPresented: $showSmart) {
            SmartStudio(shot: workingCopy) { look in
                change { $0.grade.smart = look }
            }
        }
        .sheet(isPresented: $showExport) {
            ExportView(shots: [workingCopy])
        }
        .sheet(isPresented: $showInfo) { PhotoInfo(shot: workingCopy, stars: $stars) }
        .fullScreenCover(isPresented: $fullPreview) {
            if let preview { ZoomView(shot: workingCopy, image: preview, original: original) }
        }
        .fileImporter(isPresented: $pickingLUT, allowedContentTypes: [UTType(filenameExtension: "cube") ?? .data]) { result in
            Task {
                do {
                    let grade = try await library.importLUT(result.get())
                    change { $0.grade.cubeID = grade.cubeID; $0.grade.film = .neutral; $0.grade.strength = 1 }
                    filmGroup = .personal
                    library.toast("LUT 已加入我的预设")
                } catch { alert = error.localizedDescription }
            }
        }
        .alert("提示", isPresented: .showing($alert)) { Button("好") {} } message: { Text(alert ?? "") }
        .alert("保存调色预设", isPresented: $savingLook) {
            TextField("预设名称", text: $lookName)
            Button("取消", role: .cancel) {}
            Button("保存") {
                do { try library.saveLook(lookName, recipe.grade); library.toast("可在滤镜栏再次使用") }
                catch { alert = error.localizedDescription }
            }
        } message: { Text("保存滤镜、LUT 和调节数值，保留每张照片独立的 RAW 显影和构图。") }
        .confirmationDialog("恢复原始照片？原文件始终保留。", isPresented: $showReset, titleVisibility: .visible) {
            Button("重置所有调整", role: .destructive) { change { $0 = Recipe() } }
            Button("仅重置当前工具") { resetTool() }
        }
    }

    private var livePreview: Bool {
        guard let groupStart else { return false }
        return tool != .crop || groupStart.crop.straight != recipe.crop.straight
    }

    // 处理期间保留上一帧，只在按钮的图标位置反馈进度。再次点击仍可取消优化。
    private var switchingAuto: Bool {
        guard renderer.rendering, let displayed = renderer.displayed else { return false }
        return displayed.recipe.grade.auto != recipe.grade.auto
    }

    private var workingCopy: Shot {
        var current = shot
        current.recipe = recipe
        current.stars = stars
        current.favorite = favorite
        return current
    }

    private var heading: some View {
        HStack(spacing: 5) {
            Button {
                if persist() { dismiss() }
            } label: {
                Image(systemName: "chevron.left").font(.headline).frame(width: 37, height: 45)
            }.accessibilityLabel("完成编辑")
            Text(shot.name).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button {
                if let previous = undo.popLast() { redo.append(recipe); recipe = previous }
            } label: { Image(systemName: "arrow.uturn.backward").frame(width: 35, height: 44) }
                .disabled(undo.isEmpty).accessibilityLabel("撤销")
            Button {
                if let next = redo.popLast() { undo.append(recipe); recipe = next }
            } label: { Image(systemName: "arrow.uturn.forward").frame(width: 35, height: 44) }
                .disabled(redo.isEmpty).accessibilityLabel("重做")
            Menu {
                Button("照片信息与评级", systemImage: "info.circle") { showInfo = true }
                Button(showHistogram ? "关闭直方图" : "显示直方图", systemImage: "chart.bar") { showHistogram.toggle() }
                Button("保存调色预设", systemImage: "bookmark") { lookName = ""; savingLook = true }
                Button("导入 .cube LUT", systemImage: "cube") { tool = .film; pickingLUT = true }
                Button("复制配方", systemImage: "doc.on.doc") { library.copied = recipe; library.toast("已复制，可在图库批量粘贴") }
                if let copy = library.copied {
                    Button("粘贴调色", systemImage: "doc.on.clipboard") { change { $0.grade = copy.grade } }
                }
                Button("重置", systemImage: "arrow.counterclockwise", role: .destructive) { showReset = true }
                Button("放弃本次编辑", systemImage: "xmark", role: .destructive) { dismiss() }
            } label: { Image(systemName: "ellipsis.circle").font(.title3).frame(width: 40, height: 44) }
                .accessibilityLabel("更多编辑操作")
        }.foregroundStyle(.white).padding(.horizontal, 10).padding(.vertical, 5)
    }

    private var imageArea: some View {
        ZStack {
            Color.black
            if let current = comparing ? original : (preview ?? original) {
                if tool == .crop && !comparing {
                    Image(uiImage: current).resizable().scaledToFit()
                        .overlay {
                            if renderer.displayed?.cropping == true {
                                CropOverlay(crop: $recipe.crop, group: grouping)
                            }
                        }.padding(15)
                } else {
                    Image(uiImage: current).resizable().scaledToFit()
                        .accessibilityLabel(comparing ? "原图" : "照片预览")
                        .accessibilityIdentifier("editor-photo")
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { if preview != nil { fullPreview = true } }
                        .onLongPressGesture(minimumDuration: 0.22, maximumDistance: 14) { } onPressingChanged: { active in
                            if tool != .crop { comparing = active }
                        }
                }
            } else if failed == nil { ProgressView() }
            if let failed {
                VStack(spacing: 12) {
                    Image(systemName: "photo.badge.exclamationmark").font(.largeTitle)
                    Text(failed).font(.subheadline).multilineTextAlignment(.center)
                }.padding().background(.ultraThinMaterial, in: .rect(cornerRadius: 16)).padding()
            }
            if comparing {
                Text("原图").font(.footnote.bold()).padding(9).background(.black.opacity(0.72), in: Capsule())
                    .frame(maxHeight: .infinity, alignment: .top).padding()
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .clipped()
        .overlay(alignment: .bottomLeading) {
            if showHistogram, let image = comparing ? original : preview { Histogram(image: image).padding(10).allowsHitTesting(false) }
        }
        .overlay(alignment: .topTrailing) {
            if renderer.rendering && preview != nil && groupStart == nil && !switchingAuto {
                ProgressView().controlSize(.small).padding(12).allowsHitTesting(false)
            }
        }
    }

    private var photoStatus: some View {
        HStack(spacing: 9) {
            Button { favorite.toggle() } label: {
                Image(systemName: favorite ? "heart.fill" : "heart").foregroundStyle(favorite ? Color.gold : .white).frame(width: 32, height: 40)
            }.accessibilityLabel(favorite ? "取消收藏" : "收藏")
            Button { showInfo = true } label: {
                HStack(spacing: 5) {
                    if shot.origin == .sample { Text("样片 ·") }
                    Text(recipe.raw.cameraPreview == true ? "机内预览" : shot.profile?.mode.rawValue ?? shot.ext.uppercased())
                    if stars > 0 { Text("★ \(stars)") }
                    Image(systemName: "info.circle")
                }.font(.caption.weight(.medium)).foregroundStyle(shot.raw ? Color.gold : Color.subtle)
            }
            Spacer()
            Text("按住对比").font(.caption).foregroundStyle(Color.subtle)
                .padding(.horizontal, 8).frame(height: 38).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in comparing = true }.onEnded { _ in comparing = false })
            Button {
                if tool == .crop { tool = .adjust }
                else if preview != nil { fullPreview = true }
            } label: {
                Image(systemName: tool == .crop ? "checkmark.circle.fill" : "arrow.up.left.and.arrow.down.right").frame(width: 32, height: 38)
            }.foregroundStyle(tool == .crop ? Color.gold : Color.white).accessibilityLabel(tool == .crop ? "确认裁切" : "放大查看")
        }.padding(.horizontal, 13)
    }

    @ViewBuilder private var controls: some View {
        switch tool {
        case .film: films
        case .adjust:
            VStack(spacing: 13) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if recipe.grade.auto {
                            Button { showAutoControls = true } label: {
                                Tag(text: "自动优化", active: showAutoControls)
                            }
                        }
                        ForEach(Tone.allCases, id: \.self) { tone in
                            Button { toolValue = tone; showAutoControls = false } label: {
                                Tag(text: tone.rawValue + (recipe.grade[keyPath: tone.path] == 0 ? "" : " ·"),
                                    active: toolValue == tone && !(showAutoControls && recipe.grade.auto))
                            }
                        }
                    }.padding(.horizontal, 15)
                }.frame(height: 38)
                if showAutoControls && recipe.grade.auto {
                    valueSlider("强度", path: \.grade.autoMix, range: 0...1, initial: 0.85)
                    Text(renderer.autoCaption ?? "正在分析光线和色彩…").font(.caption).foregroundStyle(Color.subtle)
                } else {
                    valueSlider(toolValue.rawValue, path: (\Recipe.grade).appending(path: toolValue.path), range: toolValue.range)
                    Text("滑动实时预览 · 轻点数值复位").font(.caption).foregroundStyle(Color.subtle)
                }
            }
        case .raw:
            RawControls(recipe: $recipe, shot: shot, grouping: grouping, change: change)
        case .crop: cropTools
        case .border:
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Border.allCases, id: \.self) { border in
                        Button { change { $0.border = border; $0.cameraMark = nil } } label: {
                            StyleThumb(shot: shot, recipe: Recipe(border: border), title: border.rawValue, active: recipe.cameraMark == nil && recipe.border == border)
                        }
                    }
                }.padding(.horizontal, 15)
            }
        case .mark: MarkControls(shot: shot, recipe: recipe, change: change)
        }
    }

    private var films: some View {
        VStack(spacing: 4) {
            FilmBrowser(shot: shot, recipe: recipe, group: $filmGroup, importing: $pickingLUT,
                        alert: $alert, change: change)
            valueSlider("强度", path: \.grade.strength, range: 0...1, initial: recipe.grade.film.startingStrength)
                .disabled(recipe.grade.film == .neutral && recipe.grade.cubeID == nil)
        }
    }

    private var cropTools: some View {
        VStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Ratio.allCases, id: \.self) { ratio in
                        Button {
                            let rotated = recipe.crop.turns % 2 != 0
                            let source = CGSize(width: rotated ? shot.height : shot.width, height: rotated ? shot.width : shot.height)
                            change { $0.crop.setRatio(ratio, source: source) }
                        } label: {
                            Tag(text: ratio.rawValue, active: recipe.crop.activeRatio == ratio)
                        }
                    }
                }.padding(.horizontal, 15)
            }.frame(height: 37)
            valueSlider("校正", path: \.crop.straight, range: -20...20)
            HStack(spacing: 8) {
                Button { change { $0.crop.rotateClockwise() } } label: {
                    Image(systemName: "rotate.right").frame(width: 34, height: 40)
                }.accessibilityLabel("旋转")
                Button { change { $0.crop.flip() } } label: {
                    Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right").frame(width: 34, height: 40)
                }.accessibilityLabel("镜像")
                Button("透视") { precision = .perspective }
                Spacer(minLength: 0)
                Button("重置") { change { $0.crop = Framing() } }
                    .disabled(recipe.crop == Framing()).accessibilityLabel("重置裁切")
                Button("完成裁切") { tool = .adjust }.buttonStyle(GoldButton(compact: true))
            }.padding(.horizontal, 16).font(.subheadline)
            Text("拉动边角调整大小 · 拖动框内移动选区").font(.caption2).foregroundStyle(Color.subtle)
        }
    }

    private func valueSlider(_ title: String, path: WritableKeyPath<Recipe, Double>, range: ClosedRange<Double>, initial: Double = 0) -> some View {
        HStack {
            Text(title).font(.subheadline).frame(minWidth: 44)
            Slider(value: $recipe[dynamicMember: path], in: range, step: 0.01, onEditingChanged: grouping)
                .accessibilityLabel(title)
            Button { change { $0[keyPath: path] = initial } } label: {
                Text(title == "强度" ? recipe[keyPath: path].formatted(.percent.precision(.fractionLength(0))) : String(format: "%.2f", recipe[keyPath: path])).font(.caption.monospacedDigit()).frame(width: 48, height: 34)
            }.accessibilityLabel("重置" + title)
        }.padding(.horizontal, 16)
    }

    private func grouping(_ active: Bool) {
        if active { groupStart = recipe }
        else {
            if let before = groupStart, before != recipe { remember(before) }
            groupStart = nil
        }
    }

    private func remember(_ old: Recipe) {
        if undo.count >= 80 { undo.removeFirst() }
        undo.append(old)
        redo.removeAll()
    }

    private func change(_ edit: (inout Recipe) -> Void) {
        var next = recipe
        edit(&next)
        if next != recipe { remember(recipe); recipe = next }
    }

    private func resetTool() {
        change {
            switch tool {
            case .film: $0.grade.film = .neutral; $0.grade.strength = 1; $0.grade.cubeID = nil
            case .adjust: $0.grade = Grade(film: $0.grade.film, strength: $0.grade.strength, cubeID: $0.grade.cubeID, smart: $0.grade.smart, pro: $0.grade.pro)
            case .raw: $0.raw = RAWOptions()
            case .crop: $0.crop = Framing()
            case .border: $0.border = .off; $0.cameraMark = nil
            case .mark: $0.text = ""; $0.showDate = false; $0.signature = .right; $0.cameraMark = nil
            }
        }
    }

    private func persist() -> Bool {
        do {
            try library.save(workingCopy)
            return true
        } catch { alert = error.localizedDescription; return false }
    }
}
