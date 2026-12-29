import SwiftUI

private struct ParameterDraft: Identifiable {
    let id = UUID()
    let mark: CameraMark
}

struct MarkControls: View {
    let shot: Shot
    let recipe: Recipe
    let change: ((inout Recipe) -> Void) -> Void
    @State private var draft: ParameterDraft?
    @State private var signature = false

    private var fields: CaptureFields { recipe.cameraMark?.custom ?? shot.automaticFields }

    var body: some View {
        VStack(spacing: recipe.cameraMark == nil ? 10 : 4) {
            HStack(spacing: 10) {
                Button {
                    if recipe.cameraMark != nil { change { $0.cameraMark = nil } }
                    else { apply(CameraMark()) }
                } label: {
                    HStack(spacing: 6) {
                        Text("Nikon").font(.system(size: 17, weight: .black)).italic()
                        Text("参数水印")
                        if recipe.cameraMark != nil { Image(systemName: "checkmark.circle.fill") }
                    }
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .foregroundStyle(recipe.cameraMark != nil ? Color.black : Color.gold)
                    .background(recipe.cameraMark != nil ? Color.gold : Color.gold.opacity(0.11), in: Capsule())
                }
                .accessibilityLabel("尼康参数水印")
                .accessibilityValue(recipe.cameraMark == nil ? "未开启" : "已开启")
                Button { signature = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "signature")
                        Text("文字签名")
                        if !recipe.text.isEmpty || recipe.showDate { Image(systemName: "checkmark.circle.fill") }
                    }
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .foregroundStyle(!recipe.text.isEmpty || recipe.showDate ? Color.gold : Color.white)
                    .background(Color.tile, in: Capsule())
                }.accessibilityLabel("文字签名")
            }.font(.subheadline.weight(.medium))
            if let active = recipe.cameraMark {
                FontStrip(font: Binding(get: { active.font }, set: { next in
                    change { $0.cameraMark?.font = next }
                }))
            }
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(fields.camera.isEmpty ? (fields.isEmpty ? "未找到拍摄信息" : "拍摄参数") : fields.camera)
                            .font(.subheadline.weight(.semibold)).lineLimit(1)
                        if recipe.cameraMark?.custom != nil {
                            Text("手动").font(.caption2).foregroundStyle(Color.gold)
                        } else if shot.sampleFields {
                            Text("示例参数").font(.caption2).foregroundStyle(Color.gold)
                        }
                    }
                    Text(fields.line.isEmpty ? "缺失的参数可以手动补填" : fields.line)
                        .font(.caption).foregroundStyle(Color.subtle).lineLimit(1).minimumScaleFactor(0.7)
                }
                Spacer(minLength: 1)
                Button {
                    draft = ParameterDraft(mark: recipe.cameraMark ?? CameraMark())
                } label: {
                    Label(fields.isEmpty ? "补填" : "字色与参数", systemImage: "slider.horizontal.3")
                        .font(.subheadline).frame(minHeight: 39)
                }.accessibilityLabel("调整水印参数")
            }.padding(.horizontal, 3)
            CanvasPicker(selection: Binding(get: { recipe.cameraMark?.canvas ?? .fit }, set: { shape in
                var mark = recipe.cameraMark ?? CameraMark()
                mark.canvas = shape
                apply(mark)
            }))
        }
        .padding(.horizontal, 16)
        .dynamicTypeSize(...DynamicTypeSize.large)
        .sheet(item: $draft) { entry in
            ParameterEditor(shot: shot, mark: entry.mark) { mark in change { $0.cameraMark = mark } }
        }
        .sheet(isPresented: $signature) {
            SignatureEditor(shot: shot, recipe: recipe, change: change)
        }
    }

    private func apply(_ mark: CameraMark) {
        if (mark.custom ?? shot.automaticFields).isEmpty {
            draft = ParameterDraft(mark: mark)
        } else {
            change { $0.cameraMark = mark }
        }
    }
}

private struct FontStrip: View {
    @Binding var font: MarkFont

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(MarkFont.allCases, id: \.self) { item in
                        let active = font == item
                        Button { font = item } label: {
                            HStack(spacing: 6) {
                                Text("35mm")
                                    .font(Font(item.face(size: 16, model: true)))
                                    .fixedSize()
                                Text(item.rawValue).font(.system(size: 12, weight: active ? .semibold : .regular))
                            }
                            .foregroundStyle(active ? Color.gold : .white)
                            .padding(.horizontal, 11)
                            .frame(height: 36)
                            .background(active ? Color.gold.opacity(0.11) : Color.tile, in: .rect(cornerRadius: 11))
                            .overlay { if active { RoundedRectangle(cornerRadius: 11).strokeBorder(Color.gold, lineWidth: 1.2) } }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("字体" + item.rawValue)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .id(item)
                    }
                }
            }
            .frame(height: 40)
            .onAppear { reader.scrollTo(font, anchor: .center) }
            .onChange(of: font) { _, face in
                withAnimation(.easeOut(duration: 0.16)) { reader.scrollTo(face, anchor: .center) }
            }
        }
    }
}

private struct MarkTypography: View {
    @Binding var mark: CameraMark

    var body: some View {
        FontStrip(font: $mark.font)
        HStack(spacing: 6) {
            ForEach(MarkInk.allCases, id: \.self) { ink in
                Button { mark.color = ink } label: {
                    Circle().fill(Color(uiColor: ink.uiColor))
                        .frame(width: 27, height: 27)
                        .overlay { if mark.color == ink { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.black) } }
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("字色" + ink.rawValue)
                .accessibilityAddTraits(mark.color == ink ? .isSelected : [])
            }
        }
        HStack {
            Text("字号").font(.subheadline)
            Slider(value: $mark.scale, in: 0.8...1.22, step: 0.01).accessibilityLabel("水印字号")
            Button { mark.scale = 1 } label: {
                Text(mark.scale.formatted(.percent.precision(.fractionLength(0))))
                    .font(.caption.monospacedDigit()).frame(width: 44, height: 34)
            }.buttonStyle(.plain).foregroundStyle(Color.gold).accessibilityLabel("恢复默认字号")
        }
    }
}

struct CanvasPicker: View {
    @Binding var selection: MarkCanvas

    var body: some View {
        HStack(spacing: 10) {
            Text("画幅").font(.caption).foregroundStyle(Color.subtle)
            Picker("水印画幅", selection: $selection) {
                ForEach(MarkCanvas.allCases, id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented)
        }
    }
}

private struct ParameterEditor: View {
    let shot: Shot
    let save: (CameraMark) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var mark: CameraMark
    @State private var fields: CaptureFields
    @State private var error: String?

    init(shot: Shot, mark: CameraMark, save: @escaping (CameraMark) -> Void) {
        self.shot = shot
        self.save = save
        _mark = State(initialValue: mark)
        _fields = State(initialValue: mark.custom ?? shot.automaticFields)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Image(uiImage: CameraMat.sample(fields, mark: mark))
                        .resizable().scaledToFit()
                        .background(LinearGradient(colors: [Color(white: 0.27), Color(white: 0.09)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing), in: .rect(cornerRadius: 10))
                        .accessibilityLabel("水印预览 " + fields.camera + " " + fields.line)
                    MarkTypography(mark: $mark)
                } header: { Text("字体与颜色") }
                Section {
                    CanvasPicker(selection: $mark.canvas)
                    HStack {
                        Text("背景虚化").font(.subheadline)
                        Slider(value: $mark.blur, in: 0...1)
                        Text(mark.blur.formatted(.percent.precision(.fractionLength(0))))
                            .font(.caption.monospacedDigit()).frame(width: 40)
                    }
                }
                Section {
                    item("机身", $fields.camera, "Nikon Z 50II", keyboard: .default)
                    item("焦距", $fields.focal, "50", unit: "mm")
                    item("光圈", $fields.aperture, "1.8", unit: "f 值")
                    item("快门", $fields.shutter, "1/250", unit: "秒", keyboard: .numbersAndPunctuation)
                    item("感光度", $fields.iso, "100", unit: "ISO", keyboard: .numberPad)
                } header: {
                    Text(shot.sampleFields ? "内置样片 · 示例参数" : "拍摄参数")
                } footer: {
                    Text("留空即可隐藏该项。修改只影响这张照片的水印，原始拍摄信息不变。")
                }
                Section {
                    Button(shot.sampleFields ? "恢复示例参数" : "重新读取原片参数") { fields = shot.automaticFields }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("参数水印").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        do {
                            let clean = try fields.validated()
                            mark.custom = clean == shot.automaticFields ? nil : clean
                            save(mark)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }
            }
            .alert("检查拍摄参数", isPresented: .showing($error)) { Button("好") {} } message: { Text(error ?? "") }
        }
    }

    private func item(_ name: String, _ binding: Binding<String>, _ hint: String, unit: String = "",
                      keyboard: UIKeyboardType = .decimalPad) -> some View {
        HStack {
            Text(name).font(.subheadline)
            TextField(hint, text: Binding(get: { binding.wrappedValue }, set: { binding.wrappedValue = String($0.prefix(48)) }))
                .multilineTextAlignment(.trailing).autocorrectionDisabled().keyboardType(keyboard)
                .accessibilityLabel(name)
            if !unit.isEmpty { Text(unit).font(.caption).foregroundStyle(Color.subtle) }
        }
    }
}

private struct SignatureEditor: View {
    let shot: Shot
    let change: ((inout Recipe) -> Void) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Recipe
    @AppStorage("stamp") private var stamp = ""

    init(shot: Shot, recipe: Recipe, change: @escaping ((inout Recipe) -> Void) -> Void) {
        self.shot = shot
        self.change = change
        _draft = State(initialValue: recipe)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("输入签名或版权文字", text: Binding(get: { draft.text }, set: { draft.text = String($0.prefix(48)) }))
                    if !stamp.isEmpty { Button("使用常用签名") { draft.text = String(stamp.prefix(48)) } }
                    Picker("位置", selection: $draft.signature) {
                        ForEach(Signature.allCases, id: \.self) { Text($0.rawValue) }
                    }.pickerStyle(.segmented)
                    Toggle("显示日期", isOn: $draft.showDate)
                } footer: {
                    Text(shot.date == nil ? "照片没有拍摄时间，日期使用导入日。" : "日期取自拍摄时间，可与参数水印同时使用。")
                }
                Button("移除文字和日期") { draft.text = ""; draft.showDate = false; apply() }
                    .disabled(draft.text.isEmpty && !draft.showDate)
            }
            .navigationTitle("文字签名").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { apply() } }
            }
        }.presentationDetents([.medium, .large])
    }

    private func apply() {
        change {
            $0.text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
            $0.signature = draft.signature
            $0.showDate = draft.showDate
        }
        dismiss()
    }
}

private struct MarkPreview: View {
    let shot: Shot
    let mark: CameraMark?
    let dragging: Bool
    @StateObject private var preview = PreviewController()

    var body: some View {
        let request = PreviewRequest(recipe: shot.withMark(mark), live: dragging)
        Group {
            if let failure = preview.failure {
                Text(failure).font(.subheadline).multilineTextAlignment(.center).padding()
            } else if let image = preview.image {
                Image(uiImage: image).resizable().scaledToFit()
            } else { ProgressView() }
        }
        .onChange(of: request, initial: true) { _, next in preview.request(next, for: shot) }
        .onDisappear { preview.stop() }
    }
}

struct BatchMarkView: View {
    let shots: [Shot]
    let done: () -> Void
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var style = CameraMark()
    @State private var removing = false
    @State private var error: String?
    @State private var dragging = false

    var body: some View {
        let mark: CameraMark? = removing ? nil : style
        let available = shots.filter { $0.canApplyMark(mark) }
        NavigationStack {
            VStack(spacing: 10) {
                Picker("水印", selection: $removing) {
                    Text("尼康参数水印").tag(false)
                    Text("移除参数水印").tag(true)
                }.pickerStyle(.segmented)
                ZStack {
                    Color.black
                    if let first = available.first {
                        MarkPreview(shot: first, mark: mark, dragging: dragging).id(first.id)
                    } else {
                        Text(removing ? "所选照片没有参数水印" : "没有可用的拍摄信息\n请在单张编辑中补填参数")
                            .foregroundStyle(Color.subtle).multilineTextAlignment(.center)
                    }
                }
                .clipShape(.rect(cornerRadius: 12))
                if !removing {
                    MarkTypography(mark: $style)
                    CanvasPicker(selection: $style.canvas)
                    HStack {
                        Text("背景虚化").font(.subheadline)
                        Slider(value: $style.blur, in: 0...1, onEditingChanged: { dragging = $0 })
                            .accessibilityLabel("背景虚化")
                    }
                }
                VStack(spacing: 4) {
                    Text(removing ? "保留文字签名、构图和调色。" : "逐张匹配机型和参数，保留原有调色与构图。")
                    if !removing && available.contains(where: { $0.sampleFields }) { Text("内置样片使用示例参数。") }
                    if shots.count > available.count {
                        Text(removing ? "跳过 \(shots.count - available.count) 张未加水印的照片。" :
                              "跳过 \(shots.count - available.count) 张无参数或无法显影的照片。")
                    }
                }.smallCaption().multilineTextAlignment(.center)
                Button(removing ? "移除 \(available.count) 张的水印" : "应用到 \(available.count) 张") {
                    do {
                        try library.applyMark(mark, to: Set(available.map(\.id)))
                        done()
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }.buttonStyle(GoldButton()).disabled(available.isEmpty)
            }.padding(17)
                .navigationTitle("批量水印").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("取消") { dismiss() } }
                .alert("提示", isPresented: .showing($error)) { Button("好") {} } message: { Text(error ?? "") }
        }
    }
}
