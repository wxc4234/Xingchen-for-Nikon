import SwiftUI

struct PrecisionView: View {
    let shot: Shot
    let mode: StudioTool
    let apply: (Recipe) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var preview = PreviewController()
    @State private var local: LocalWorkspace
    @State private var pro: ProColor
    @State private var geometry: Keystone
    @State private var color = 0
    @State private var group = 0
    @State private var dragging = false
    @State private var detection: MaskKind?
    private var detecting: Bool { detection != nil }
    @GestureState private var painting = false
    @State private var choices = [SelectionOption]()
    @State private var error: String?
    @State private var before: UIImage?
    @State private var source: CGImage?
    @GestureState private var comparing = false

    init(shot: Shot, mode: StudioTool, apply: @escaping (Recipe) -> Void) {
        self.shot = shot
        self.mode = mode
        self.apply = apply
        var workspace = LocalWorkspace(edit:shot.recipe.local ?? LocalEdits())
        if !workspace.edit.layers.isEmpty { workspace.focus(workspace.edit.layers.count-1) }
        else if !workspace.edit.fixes.isEmpty { workspace.focus(-1) }
        _local = State(initialValue:workspace)
        _pro = State(initialValue:shot.recipe.grade.pro ?? ProColor())
        _geometry = State(initialValue:shot.recipe.crop.keystone ?? Keystone())
    }

    private var result: Recipe {
        var next = shot.recipe
        switch mode {
        case .color: next.grade.pro = pro.isEmpty ? nil : pro
        case .local: next.local = local.edit.empty ? nil : local.edit
        case .perspective: next.crop.keystone = geometry == Keystone() ? nil : geometry
        }
        return next
    }

    private func visible(_ input: Recipe) -> Recipe {
        var copy = input
        if mode == .local { copy.crop = Framing() }
        copy.cameraMark = nil
        copy.border = .off
        copy.text = ""
        copy.showDate = false
        return copy
    }

    var body: some View {
        VStack(spacing:0) {
            HStack {
                Button("取消") { dismiss() }
                Spacer()
                Text(mode.rawValue).font(.headline)
                Spacer()
                Button("应用") { apply(result); dismiss() }
                    .buttonStyle(GoldButton(compact:true))
                    .disabled(detecting || dragging || painting || preview.failure != nil ||
                              preview.displayed != PreviewRequest(recipe:visible(result),live:false))
                    .accessibilityIdentifier("precision-apply")
            }.padding(.horizontal,16).frame(height:52)
            GeometryReader { geo in
                if geo.size.width > geo.size.height * 1.28 {
                    HStack(spacing:0) {
                        photo
                        controls.frame(width:min(390,geo.size.width*0.51))
                    }
                } else {
                    VStack(spacing:0) {
                        photo
                        controls.frame(height:min(284,geo.size.height*0.53))
                    }
                }
            }
        }
        .background(Color.ink.ignoresSafeArea()).tint(Color.gold)
        .foregroundStyle(.white).preferredColorScheme(.dark)
        .onChange(of:PreviewRequest(recipe:visible(result),live:dragging),initial:true) { _, request in
            preview.request(request,for:shot)
        }
        .task { before = try? await RenderEngine.shared.render(shot,visible(shot.recipe),limit:1440) }
        .task(id: detection) {
            if let kind = detection { await recognize(kind) }
        }
        .onChange(of: painting) { _, active in
            // 系统中断笔划时没有 onEnded，丢弃未落下的笔和取样点，避免串到下一笔。
            if !active { local.pending = nil; local.spot = nil }
        }
        .onDisappear { preview.stop() }
        .confirmationDialog("选择人物（从左至右）",isPresented:Binding(get:{ !choices.isEmpty },set:{ if !$0 { choices=[] } }),
                            titleVisibility:.visible) {
            ForEach(choices) { choice in
                Button(choice.name) { local.add(choice.layer) }
            }
            Button("取消",role:.cancel) {}
        }
        .alert("提示",isPresented:.showing($error)) { Button("好") { error = nil } } message: { Text(error ?? "") }
    }

    private var photo: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let current = comparing ? before : preview.image ?? before {
                    let scale = min(geo.size.width/max(1,current.size.width),geo.size.height/max(1,current.size.height))
                    let size = CGSize(width:current.size.width*scale,height:current.size.height*scale)
                    canvas(current,size)
                } else if preview.failure == nil { ProgressView() }
                if let failure = preview.failure { Text(failure).padding().background(Color.bar) }
                if detecting { ProgressView("正在识别选区").padding().background(Color.bar,in:RoundedRectangle(cornerRadius:12)) }
            }
        }
    }

    private func canvas(_ image: UIImage, _ size: CGSize) -> some View {
        ZStack {
            Image(uiImage:image).resizable()
            if !comparing && mode == .local && !local.showPicker && !dragging {
                MaskOverlay(state:local,size:size)
            } else if !comparing && mode == .perspective {
                Path { path in
                    for i in 1...3 {
                        let x = size.width*CGFloat(i)/4, y = size.height*CGFloat(i)/4
                        path.move(to:CGPoint(x:x,y:0)); path.addLine(to:CGPoint(x:x,y:size.height))
                        path.move(to:CGPoint(x:0,y:y)); path.addLine(to:CGPoint(x:size.width,y:y))
                    }
                }.stroke(.white.opacity(0.55),lineWidth:0.8)
            }
        }
        .frame(width:size.width,height:size.height).clipped().contentShape(Rectangle())
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(mode.rawValue+"预览")
        .accessibilityIdentifier("precision-photo")
        .gesture(DragGesture(minimumDistance:0)
            .updating($painting) { _, flag, _ in flag = mode == .local }
            .onChanged { value in
                if mode == .local && !detecting { paint(value,size,false) }
            }
            .onEnded { value in
                if mode == .local && !detecting { paint(value,size,true) }
                if mode == .color && group == 0 { sample(image,normalize(value.location,size)) }
            })
    }

    private func normalize(_ p: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x:max(0,min(1,p.x/max(1,size.width))),y:max(0,min(1,p.y/max(1,size.height))))
    }

    private func paint(_ value: DragGesture.Value, _ size: CGSize, _ done: Bool) {
        local.move(from:normalize(value.startLocation,size),to:normalize(value.location,size),size:size,finished:done)
    }

    private func sample(_ image: UIImage, _ point: CGPoint) {
        guard let cg = image.cgImage,let pixels = try? PixelSample(cg,edge:256) else { return }
        let x = min(pixels.width-1,Int(point.x*CGFloat(pixels.width)))
        let y = min(pixels.height-1,Int(point.y*CGFloat(pixels.height)))
        let rgb = pixels.rgb(y*pixels.width+x)
        color = ProColor.nearest(ProColor.hue(Double(rgb.x),Double(rgb.y),Double(rgb.z)))
    }

    private var controls: some View {
        VStack(spacing:4) {
            HStack(spacing:8) {
                Button("重置") {
                    switch mode {
                    case .local: local = LocalWorkspace(edit:LocalEdits())
                    case .color: pro = ProColor()
                    case .perspective: geometry = Keystone()
                    }
                }.foregroundStyle(Color.gold).frame(minHeight:36)
                Spacer(minLength:0)
                Text(caption).lineLimit(2).minimumScaleFactor(0.8).foregroundStyle(Color.subtle)
                Spacer(minLength:0)
                Text("按住对比").foregroundStyle(comparing ? Color.gold : .white)
                    .frame(minHeight:36).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance:0).updating($comparing) { _, flag, _ in flag = true })
                    .opacity(before == nil ? 0.4 : 1).allowsHitTesting(before != nil)
            }.font(.caption)
            ScrollView {
                switch mode {
                case .color: ProControls(pro:$pro,group:$group,color:$color,dragging:$dragging)
                case .local: LocalControls(state:$local,dragging:$dragging,choose:choose)
                case .perspective:
                    VStack(spacing:14) {
                        StudioSlider(title:"垂直",value:$geometry.vertical,dragging:$dragging)
                        StudioSlider(title:"水平",value:$geometry.horizontal,dragging:$dragging)
                        Text("校正将裁去部分边缘，可以继续调整裁切。").foregroundStyle(Color.subtle).font(.footnote)
                    }
                }
            }.scrollBounceBehavior(.basedOnSize)
        }.padding(.horizontal,14).background(Color.bar).disabled(detecting)
    }

    private var caption: String {
        if comparing { return "进入前" }
        if mode == .local { return local.message }
        if mode == .perspective { return "沿参考线校正" }
        return "点按数值还原该项"
    }

    private func choose(_ kind: MaskKind) {
        guard kind.detected else {
            var mask = LocalMask(kind:kind)
            mask.ev = 30
            local.add(mask)
            return
        }
        detection = kind
    }

    private func recognize(_ kind: MaskKind) async {
        defer { if detection == kind { detection = nil } }
        do {
            if source == nil {
                let frame = try await RenderEngine.shared.render(shot,Recipe(raw:shot.recipe.raw),limit:1200)
                try Task.checkCancellation()
                source = frame.cgImage
            }
            guard let image = source else { throw Note("无法读取原片") }
            let options = try await Task.detached(priority:.userInitiated) {
                try SceneVision.selection(kind,image:image)
            }.value
            try Task.checkCancellation()
            if options.count == 1, let option = options.first { local.add(option.layer) }
            else { choices = options }
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}
