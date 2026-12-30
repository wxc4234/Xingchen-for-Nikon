import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

private struct SmartFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .data] }
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct SmartStudio: View {
    private enum Panel: String, CaseIterable { case picks = "推荐", reference = "参考图", mine = "我的滤镜" }
    let shot: Shot
    let apply: (SmartLook?) -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: Library
    @StateObject private var preview = PreviewController()
    @State private var before: UIImage?
    @State private var analysis: SmartAnalysis?
    @State private var scene = SmartScene.daylight
    @State private var extra = false
    @State private var draft: SmartLook?
    @State private var panel = Panel.picks
    @GestureState private var comparing = false
    @State private var dragging = false
    @State private var picked: PhotosPickerItem?
    @State private var reference: UIImage?
    @State private var matched: SmartLook?
    @State private var reading = false
    @State private var chooseSample = false
    @State private var openPicker = false
    @State private var suggestion: String?
    @State private var importing = false
    @State private var outgoing: SmartFile?
    @State private var asCube = false
    @State private var exporting = false
    @State private var name = ""
    @State private var naming = false
    @State private var replacing: String?
    @State private var pending: SmartLook?
    @State private var keepDraft = false
    @State private var deleting: String?
    @State private var error: String?

    private func with(_ look: SmartLook?) -> Recipe {
        var recipe = shot.recipe
        recipe.grade.smart = look
        return recipe
    }

    private var strength: Binding<Double> {
        Binding(get: { Double(draft?.strength ?? 0) }, set: { draft?.strength = Int($0.rounded()) })
    }

    private var active: SmartLook? { draft?.strength == 0 ? nil : draft }
    // 应用、保存和导出都以同一份最终预览为准，不能把尚未渲染成功的候选写进滤镜库。
    private var previewReady: Bool {
        analysis != nil && !reading && !dragging && !preview.rendering && preview.failure == nil &&
            preview.displayed == PreviewRequest(recipe: with(draft), live: false)
    }

    private var professional: SmartLook? { SmartLook.combining(nil,with:shot.recipe.grade.pro) }
    private var combined: SmartLook? {
        guard let active else { return nil }
        return SmartLook.combining(active,with:shot.recipe.grade.pro)
    }

    var body: some View {
        content
            .background(Color.ink.ignoresSafeArea())
            .foregroundStyle(.white).tint(.gold)
            .overlay(alignment: .top) { ToastView().padding(.top, 51).allowsHitTesting(false) }
            .task { await prepare() }
            .onChange(of: PreviewRequest(recipe: with(draft), live: dragging)) { _, request in
                if analysis != nil { preview.request(request, for: shot) }
            }
            .onChange(of: draft) { _, look in
                // 切回上一张参考图时沿用最近一次微调。其他配方不能借用它的缩略图或建议。
                if let look, look.samePalette(as: matched) { matched = look }
            }
            .onDisappear { preview.stop() }
            .task(id: picked) {
                guard let item = picked else { return }
                await loadReference {
                    guard let file = try await item.loadTransferable(type: PickedFile.self) else {
                        throw Note("无法从相册读取参考图，请重新选择。")
                    }
                    defer { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
                    return try await RenderEngine.shared.reference(file.url)
                }
                if !Task.isCancelled { picked = nil }
            }
            .photosPicker(isPresented: $openPicker, selection: $picked, matching: .images)
            .sheet(isPresented: $chooseSample) {
                SmartReferencePicker(photos: library.shots.filter { $0.id != shot.id && $0.profile?.mode != .archive }) { choice in
                    Task {
                        await loadReference {
                            switch choice {
                            case .sample(let url): return try await RenderEngine.shared.reference(url)
                            case .library(let photo): return try await RenderEngine.shared.reference(photo)
                            }
                        }
                    }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                do {
                    let url = try result.get()
                    reading = true
                    Task {
                        defer { reading = false }
                        do {
                            draft = try await Task.detached { try SmartLook.read(url) }.value
                            library.toast("正在预览配方，可直接应用或存为个人滤镜")
                        } catch { self.error = error.localizedDescription }
                    }
                }
                catch where (error as NSError).code == NSUserCancelledError { }
                catch { self.error = error.localizedDescription }
            }
            .fileExporter(isPresented: $exporting, document: outgoing,
                          contentType: asCube ? (UTType(filenameExtension: "cube") ?? .data) : .json,
                          defaultFilename: asCube ? "Xingchen.cube" : "Xingchen.json") { result in
                if case .failure(let problem) = result { error = problem.localizedDescription }
            }
            .alert(replacing == nil ? "存为个人滤镜" : "重命名滤镜", isPresented: $naming) {
                TextField("滤镜名称", text: $name)
                Button("取消", role: .cancel) {}
                Button("保存") { save() }
            } message: {
                Text(pending?.professional == nil ? "只保存智能调色参数和强度，不保存照片、定位或人脸信息。" :
                    "包含 HSL、RGB 曲线、分级和去朦胧。保留当前手动修改，不复制黑白场、纹理、局部选区和照片。")
            }
            .alert("删除「\(deleting ?? "")」？", isPresented: .showing($deleting)) {
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) {
                    guard let deleting else { return }
                    do { try library.removeSmart(deleting) }
                    catch { self.error = error.localizedDescription }
                }
            } message: { Text("已调色的照片不受影响。") }
            .alert("提示", isPresented: .showing($error)) { Button("好") {} } message: { Text(error ?? "") }
    }

    private var content: some View {
        GeometryReader { proxy in
            let size = proxy.size
            VStack(spacing: 0) {
                HStack {
                    Button("取消") { dismiss() }.frame(width: 65, height: 44)
                    Spacer()
                    Text("智能出片").font(.headline)
                    Spacer()
                    Button("应用") {
                        apply(active)
                        dismiss()
                    }.fontWeight(.semibold).foregroundStyle(Color.gold)
                        .disabled(!previewReady || (active == nil && shot.recipe.grade.smart == nil))
                        .frame(width: 65, height: 44)
                }.padding(.horizontal, 5).padding(.vertical, 4)
                if size.width > size.height && size.height < 540 {
                    HStack(spacing: 0) {
                        photo
                        ScrollView { tools }.frame(width: min(380, size.width * 0.50))
                    }
                } else {
                    photo
                    ViewThatFits(in: .vertical) {
                        tools.fixedSize(horizontal: false, vertical: true)
                        ScrollView { tools }.frame(height: size.height * 0.46)
                    }.frame(maxHeight: min(size.height * 0.54, 360))
                }
            }
        }
    }

    private var photo: some View {
        ZStack {
            Color.black
            if let image = comparing ? before : (preview.image ?? before) {
                Image(uiImage: image).resizable().scaledToFit()
                    .accessibilityLabel(comparing ? "进入前" : "智能出片预览")
            }
            if analysis == nil && error == nil || reading || preview.rendering {
                ProgressView().controlSize(.small).padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            if let failure = preview.failure {
                Text(failure).font(.callout).padding().panel()
            }
        }
        .clipped().contentShape(Rectangle())
        // 保持到抬手为止。系统打断触摸时 GestureState 也会自动切回草稿。
        .gesture(DragGesture(minimumDistance: 0).updating($comparing) { _, held, _ in held = true })
    }

    private var tools: some View {
        VStack(spacing: 8) {
            HStack {
                Text(comparing ? "进入前" : draft?.name ?? "未应用效果").lineLimit(1).fontWeight(.medium)
                if !comparing, panel == .picks, !extra, draft?.kind == .recommendation {
                    Text(scene.reason).lineLimit(1).foregroundStyle(Color.subtle)
                }
                Spacer()
                Text("按住照片对比").foregroundStyle(Color.subtle)
            }.font(.caption).frame(height: 23)
            Picker("智能工具", selection: $panel) {
                ForEach(Panel.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            Group {
                switch panel {
                case .picks: recommendations
                case .reference: references
                case .mine: personal
                }
            }.frame(height: 135).disabled(analysis == nil || reading)
            HStack {
                Text(draft?.kind == .reference ? "匹配强度" : "优化强度")
                Slider(value: strength, in: 0...100, step: 1) { dragging = $0 }.accessibilityLabel("效果强度")
                Button("\(draft?.strength ?? 0)%") {
                    let initial = draft?.professional != nil ? 100 : (draft?.kind == .reference ? 65 : 85)
                    draft?.strength = initial
                }
                    .monospacedDigit().frame(width: 45, height: 35).accessibilityLabel("重置强度")
            }.font(.subheadline).disabled(draft == nil || reading)
            HStack(spacing: 14) {
                Button("移除效果") { draft = nil }.disabled(draft == nil || reading)
                Spacer()
                if let professional {
                    Menu {
                        if let combined { Button("智能与专业调色") { askName(combined,keep:true) } }
                        Button("仅专业调色") { askName(professional,keep:true) }
                        if let active { Button("当前智能效果") { askName(active) } }
                    } label: { Label("存为个人滤镜",systemImage:"bookmark") }.disabled(!previewReady)
                } else {
                    Button { if let draft { askName(draft) } } label: {
                        Label("存为个人滤镜", systemImage: "bookmark")
                    }.disabled(active == nil || !previewReady)
                }
                Menu {
                    if let active {
                        Button("星辰配方 · JSON", systemImage: "doc") { export(active,cube:false) }
                        Button("固定颜色 · .cube", systemImage: "cube") { export(active,cube:true) }
                    }
                    if let recipe = combined ?? professional {
                        Section(combined == nil ? "仅专业调色" : "智能与专业调色") {
                            Button("专业配方 · JSON") { export(recipe,cube:false) }
                            Button("专业颜色 · .cube") { export(recipe,cube:true) }
                        }
                    }
                    Text("星辰配方保留可调参数。.cube 固化强度，不含肤色保护。")
                } label: {
                    Image(systemName: "square.and.arrow.up").frame(width: 40, height: 40)
                }.disabled((active == nil && professional == nil) || !previewReady).accessibilityLabel("导出配方")
            }.font(.subheadline)
        }.padding(.horizontal, 17).padding(.vertical, 6)
    }

    private var recommendations: some View {
        VStack(spacing: 4) {
            HStack {
                Menu {
                    ForEach(SmartScene.allCases, id: \.self) { next in
                        Button(next.rawValue) {
                            scene = next
                            extra = false
                            draft = analysis?.recommendation(next.choices[0], scene: next)
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text((scene == analysis?.scene ? "识别为" : "场景") + " · " + scene.rawValue)
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                }.accessibilityLabel("切换场景")
                Spacer()
                Button(extra ? "场景推荐" : "更多风格") { extra.toggle() }.foregroundStyle(Color.gold)
            }.font(.subheadline).frame(height: 36)
            if let analysis {
                let names = extra ? SmartScene.more : scene.choices
                let options = names.map { analysis.recommendation($0, scene: scene) }
                strip(options, personal: false)
            } else { ProgressView().frame(height: 86) }
        }
    }

    private var references: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                if let reference, draft?.kind != .reference || matched?.samePalette(as: draft) == true {
                    Button {
                        if draft?.kind == .reference { openPicker = true }
                        else if let matched { draft = matched }
                    } label: {
                        Image(uiImage: reference).resizable().scaledToFill().frame(width: 58, height: 62)
                            .clipShape(.rect(cornerRadius: 8))
                    }.accessibilityLabel(draft?.kind == .reference ? "更换参考图" : "使用上次参考图")
                }
                Button { openPicker = true } label: {
                    Label(reference == nil && draft?.kind != .reference ? "从相册选择" : "更换参考图", systemImage: "photo")
                        .frame(maxWidth: .infinity, minHeight: 44).background(Color.tile, in: Capsule())
                }.accessibilityIdentifier("smart-photo-picker")
                Button("图库与样片") { chooseSample = true }.frame(height: 44).foregroundStyle(Color.gold)
            }.frame(height: 64)
            if draft?.kind == .reference {
                HStack(spacing: 16) {
                    Toggle("肤色保护", isOn: Binding(get: { draft?.protectSkin ?? true }, set: { draft?.protectSkin = $0 }))
                    Toggle("同步明暗", isOn: Binding(get: { draft?.syncLight ?? false }, set: { draft?.syncLight = $0 }))
                }.tint(Color.gold)
                if let suggestion, matched?.samePalette(as: draft) == true {
                    Text(suggestion).font(.caption).foregroundStyle(Color.subtle)
                }
            } else {
                Text("从参考图提取色温和影调，仅在本机处理。").smallCaption().frame(height: 34)
            }
        }.font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
    }

    private var personal: some View {
        VStack(spacing: 4) {
            HStack {
                Text(library.smartLooks.isEmpty ? "个人滤镜" : "长按滤镜可管理").foregroundStyle(Color.subtle)
                Spacer()
                Button("导入配方") { importing = true }.foregroundStyle(Color.gold)
            }.font(.subheadline).frame(height: 36)
            if library.smartLooks.isEmpty {
                Text("选好效果后，点「存为个人滤镜」\n即可用于其他照片或在图库批量调色。")
                    .smallCaption().multilineTextAlignment(.center).frame(height: 86)
            } else { strip(library.smartLooks, personal: true) }
        }
    }

    private func strip(_ options: [SmartLook], personal: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 12) {
                ForEach(options, id: \.name) { look in
                    let selected = draft?.name == look.name && look.samePalette(as: draft)
                    Button {
                        if selected && !personal { draft = nil; return }
                        var next = look
                        if !personal, let current = draft, current.kind == .recommendation { next.strength = current.strength }
                        draft = next
                    } label: {
                        StyleThumb(shot: shot, recipe: with(look), title: look.name, active: selected, compact: true)
                    }
                    .accessibilityLabel(look.name).accessibilityAddTraits(selected ? .isSelected : [])
                    .contextMenu {
                        if personal {
                            Button("另存副本", systemImage: "plus.square.on.square") { askName(look) }
                            Button("重命名", systemImage: "pencil") { askName(look, rename: true) }
                            Button("删除", systemImage: "trash", role: .destructive) { deleting = look.name }
                        }
                    }
                }
            }
        }.frame(height: 86)
    }

    private func prepare() async {
        // 系统选择器中途盖住整个页面时会停止预览。取消选图后补齐未完成的那一帧。
        if analysis != nil {
            let desired = PreviewRequest(recipe: with(draft), live: false)
            if preview.displayed != desired { preview.request(desired, for: shot) }
            return
        }
        do {
            let engine = RenderEngine.shared
            before = try await engine.render(shot, shot.recipe, limit: 1440)
            let source = try await engine.analyze(shot, recipe: shot.recipe)
            try Task.checkCancellation()
            analysis = source
            scene = source.scene
            draft = shot.recipe.grade.smart ?? source.recommendation(scene.choices[0], scene: scene)
            if draft?.kind == .reference { panel = .reference }
            else if let saved = shot.recipe.grade.smart, library.smartLooks.contains(where: {
                $0.name == saved.name && $0.samePalette(as: saved)
            }) { panel = .mine }
            else if let name = draft?.name, !scene.choices.contains(name) {
                if SmartScene.more.contains(name) { extra = true }
                else if let saved = SmartScene.allCases.first(where: { $0.choices.contains(name) }) { scene = saved }
            }
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func loadReference(_ read: () async throws -> (SmartAnalysis, UIImage)) async {
        guard let analysis else { return }
        reading = true
        defer { reading = false }
        do {
            let (target, thumb) = try await read()
            try Task.checkCancellation()
            var look = analysis.matching(target)
            if let current = draft, current.kind == .reference {
                look.strength = current.strength
                look.protectSkin = current.protectSkin
                look.syncLight = current.syncLight
            }
            suggestion = analysis.advice(for: target)
            reference = thumb
            matched = look
            draft = look
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func askName(_ look: SmartLook, rename: Bool = false, keep: Bool = false) {
        keepDraft = keep
        name = look.name
        if !rename && library.smartLooks.contains(where: { $0.name == name }) {
            let prefix = String(look.name.unicodeScalars.prefix(16))
            var suffix = 2
            repeat {
                name = prefix + " " + String(suffix)
                suffix += 1
            } while library.smartLooks.contains(where: { $0.name == name })
        }
        pending = look
        replacing = rename ? look.name : nil
        naming = true
    }

    private func save() {
        guard let pending else { return }
        do {
            let saved = try library.saveSmart(pending, name: name, replacing: replacing)
            // 从手动调色合成的滤镜仅入库，避免保存动作把专业色彩再次叠回原图。
            if !keepDraft && (replacing == nil || draft == pending) { draft = saved }
            panel = .mine
            library.toast("已保存，可在图库批量调色")
        } catch { self.error = error.localizedDescription }
    }

    private func export(_ value: SmartLook,cube: Bool) {
        asCube = cube
        Task {
            do {
                outgoing = try await Task.detached { try SmartFile(value.fileData(cube: cube)) }.value
                exporting = true
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct SmartReferencePicker: View {
    enum Choice { case sample(URL), library(Shot) }
    let photos: [Shot]
    let choose: (Choice) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var samples = false

    var body: some View {
        NavigationStack {
            VStack {
                if !photos.isEmpty {
                    Picker("参考来源", selection: $samples) {
                        Text("星辰图库").tag(false)
                        Text("内置样片").tag(true)
                    }.pickerStyle(.segmented).padding(.horizontal)
                }
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130))], spacing: 18) {
                        if samples || photos.isEmpty {
                            ForEach(Demo.allCases) { sample in
                                if let url = sample.url {
                                    Button {
                                        dismiss()
                                        choose(.sample(url))
                                    } label: {
                                        SampleTile(sample: sample)
                                            .frame(width: 132, height: 166).clipShape(.rect(cornerRadius: 12))
                                    }.accessibilityLabel("参考样片" + sample.rawValue)
                                }
                            }
                        } else {
                            ForEach(photos) { photo in
                                Button {
                                    dismiss()
                                    choose(.library(photo))
                                } label: {
                                    VStack {
                                        PhotoTile(shot: photo)
                                            .frame(width: 132, height: 140).clipShape(.rect(cornerRadius: 12))
                                        Text(photo.name).lineLimit(1).font(.subheadline).frame(width: 132)
                                    }
                                }.accessibilityLabel("参考照片" + photo.name)
                            }
                        }
                    }.padding()
                }
            }
            .navigationTitle("选择参考图").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("取消") { dismiss() } }
        }.presentationDetents([.medium, .large])
    }
}
