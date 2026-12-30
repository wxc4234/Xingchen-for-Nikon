import SwiftUI

// 草稿和当前手势只留在编辑页，确认时整组写入一次历史。
struct LocalWorkspace {
    var edit: LocalEdits
    var selected = -1
    var showPicker = true
    var repairing = false
    var overlay = true
    var pen = 0
    var diameter = 65
    var size = 27
    var control = 0
    var pending: MaskStroke?
    var spot: SpotFix?

    var layer: LocalMask? {
        get { edit.layers.indices.contains(selected) ? edit.layers[selected] : nil }
        set { if let newValue, edit.layers.indices.contains(selected) { edit.layers[selected] = newValue } }
    }
    var message: String {
        if showPicker { return "选区以原片定位 · 应用时恢复构图" }
        if repairing {
            return edit.fixes.isEmpty ? "点按瑕疵或拖至干净的取样区" : "拖动金色圆点重新取样"
        }
        if pen != 0 { return pen == 1 ? "在照片上涂抹，添加选区" : "在照片上涂抹，擦除选区" }
        switch layer?.kind {
        case .linear: return "从强调区域向外拖动，设置渐变方向"
        case .radial: return "拖动调整圆心 · 滑动调整半径"
        default: return "仅调整选区 · 红色不会导出"
        }
    }

    mutating func focus(_ i: Int) {
        showPicker = false
        repairing = i < 0
        selected = i
        pen = layer?.kind == .brush ? 1 : 0
        overlay = true
        control = 0
        pending = nil
        spot = nil
    }

    mutating func add(_ mask: LocalMask) {
        edit.layers.append(mask)
        focus(edit.layers.count-1)
    }

    mutating func move(from p: CGPoint, to q: CGPoint, size frame: CGSize, finished: Bool) {
        guard !showPicker else { return }
        let unit = min(frame.width,frame.height)/1000
        let length = hypot((p.x-q.x)*frame.width,(p.y-q.y)*frame.height)
        if repairing {
            // 从上一个取样点起拖只改变样本，保留目标、半径和修复数。
            let last = edit.fixes.last
            let moving = last.map { fix in
                func distance(_ point: CGPoint) -> CGFloat {
                    hypot((p.x-point.x)*frame.width,(p.y-point.y)*frame.height)
                }
                let source = distance(fix.sample)
                return source <= max(14, CGFloat(fix.size)*unit) && source <= distance(fix.target)
            } ?? false
            guard moving || edit.fixes.count < 100 else { return }
            let radius = moving ? last?.size ?? size : size
            let edge = CGFloat(radius)*unit
            var sample = q
            if moving && length < 3 {
                spot = nil
                return
            }
            if !moving && length < 3 {
                let dx = 2.6*edge/max(1,frame.width)
                sample.x = p.x + dx <= 1 ? p.x+dx : p.x-dx
            }
            let x = min(0.49,edge/max(1,frame.width)), y = min(0.49,edge/max(1,frame.height))
            sample.x = min(1-x,max(x,sample.x))
            sample.y = min(1-y,max(y,sample.y))
            let fix = SpotFix(target:moving ? last?.target ?? p : p,sample:sample,size:radius)
            if finished {
                if moving { edit.fixes[edit.fixes.count-1] = fix }
                else { edit.fixes.append(fix) }
                spot = nil
            } else { spot = fix }
        } else if pen != 0 {
            guard let count = layer?.strokes.count, count < 512 else { return }
            if pending == nil { pending = MaskStroke(erase:pen == 2,width:diameter,points:[p]) }
            if let last = pending?.points.last, let n = pending?.points.count, n < 2048,
               hypot(q.x-last.x,q.y-last.y)>0.001 { pending?.points.append(q) }
            if finished, let stroke = pending {
                layer?.strokes.append(stroke)
                pending = nil
            }
        } else if layer?.kind == .linear && length > 3 {
            layer?.center = p
            layer?.end = q
        } else if layer?.kind == .radial { layer?.center = q }
    }
}

struct LocalControls: View {
    @Binding var state: LocalWorkspace
    @Binding var dragging: Bool
    let choose: (MaskKind) -> Void

    var body: some View {
        VStack(spacing:7) {
            HStack(spacing:5) {
                Button { state.showPicker.toggle() } label: {
                    Tag(text:"＋ 选区",active:state.showPicker)
                }.disabled(!state.repairing && state.layer == nil)
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack(spacing:6) {
                        ForEach(Array(state.edit.layers.enumerated()),id:\.offset) { i, mask in
                            Button { state.focus(i) } label: {
                                Tag(text:"\(i+1) \(mask.kind.rawValue)",active: !state.showPicker && state.selected == i)
                            }
                        }
                        if !state.edit.fixes.isEmpty || state.repairing {
                            Button { state.focus(-1) } label: {
                                Tag(text:"修复 \(state.edit.fixes.count)",active: !state.showPicker && state.repairing)
                            }
                        }
                    }
                }
                if !state.showPicker && !state.repairing {
                    Button {
                        guard state.layer != nil else { return }
                        state.edit.layers.remove(at:state.selected)
                        if state.edit.layers.isEmpty { state = LocalWorkspace(edit:state.edit) }
                        else { state.focus(state.edit.layers.count-1) }
                    } label: {
                        Image(systemName:"trash").frame(width:36,height:36)
                    }.accessibilityLabel("移除选区")
                }
            }
            if state.showPicker {
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:7),count:3),spacing:7) {
                    ForEach(MaskKind.allCases,id:\.self) { kind in
                        Button { choose(kind) } label: { tile(kind.rawValue) }
                            .disabled(state.edit.layers.count >= 12)
                    }
                    Button { state.focus(-1) } label: { tile("污点修复") }
                }
                Text(state.edit.layers.count >= 12 ? "最多 12 个选区" : "在设备上识别，选区可用画笔修正")
                    .font(.caption).foregroundStyle(Color.subtle)
            } else if state.repairing {
                StudioSlider(title:"半径",value:$state.size,range:4...100,dragging:$dragging,reset:27)
                HStack {
                    Text("已修复 \(state.edit.fixes.count) / 100").font(.footnote).foregroundStyle(Color.subtle)
                    Spacer()
                    Button("撤销修复") { _ = state.edit.fixes.popLast() }.disabled(state.edit.fixes.isEmpty)
                }
            } else if let mask = state.layer {
                row(mask)
            }
        }.font(.system(size:13,weight:.medium))
    }

    private func tile(_ title: String) -> some View {
        Text(title).frame(maxWidth:.infinity,minHeight:40).background(Color.tile,in:RoundedRectangle(cornerRadius:11))
    }

    private func binding(_ key: WritableKeyPath<LocalMask, Int>) -> Binding<Int> {
        Binding(get:{ state.layer?[keyPath:key] ?? 0 },set:{ state.layer?[keyPath:key] = $0 })
    }

    @ViewBuilder private func row(_ mask: LocalMask) -> some View {
        HStack(spacing:8) {
            Button(state.overlay ? "隐藏选区" : "显示选区") { state.overlay.toggle() }.foregroundStyle(Color.gold)
            Button("反选") { state.layer?.invertSelection(); state.overlay = true }
                .foregroundStyle(mask.inverted ? Color.gold : .white)
            Spacer()
            Button("加笔") { state.pen = state.pen == 1 && mask.kind != .brush ? 0 : 1; state.overlay = true }
                .foregroundStyle(state.pen == 1 ? Color.gold : .white)
            Button("橡皮") { state.pen = state.pen == 2 && mask.kind != .brush ? 0 : 2; state.overlay = true }
                .foregroundStyle(state.pen == 2 ? Color.gold : .white)
            Button("撤一笔") { _ = state.layer?.strokes.popLast() }.disabled(mask.strokes.isEmpty)
        }.frame(minHeight:32)
        if state.pen != 0 {
            StudioSlider(title:"笔宽",value:$state.diameter,range:5...400,dragging:.constant(false),reset:65)
        } else if mask.kind == .radial {
            StudioSlider(title:"半径",value:binding(\.radius),range:10...1000,dragging:.constant(false),reset:235)
        }
        StudioPicker(titles:["曝光","色温","饱和度","纹理","羽化"],index:$state.control)
        switch state.control {
        case 0: StudioSlider(title:"EV",value:binding(\.ev),range:-300...300,dragging:$dragging,ev:true)
        case 1: StudioSlider(title:"色温",value:binding(\.warmth),dragging:$dragging)
        case 2: StudioSlider(title:"饱和度",value:binding(\.saturation),dragging:$dragging)
        case 3: StudioSlider(title:"纹理",value:binding(\.texture),dragging:$dragging)
        default: StudioSlider(title:"羽化",value:binding(\.feather),range:0...100,dragging:.constant(false),reset:24)
        }
    }
}

struct MaskOverlay: View {
    let state: LocalWorkspace
    let size: CGSize
    @State private var bitmap: CGImage?

    var body: some View {
        ZStack {
            if let bitmap, state.overlay && !state.repairing {
                Color.red.opacity(0.53).mask(Image(decorative:bitmap,scale:1).resizable().luminanceToAlpha())
            }
            Canvas { ctx, frame in
                let unit = min(frame.width,frame.height)/1000
                func pt(_ point: CGPoint) -> CGPoint { CGPoint(x:point.x*frame.width,y:point.y*frame.height) }
                func ring(_ origin: CGPoint, _ radius: CGFloat) {
                    let circle = Path(ellipseIn:CGRect(x:origin.x-radius,y:origin.y-radius,width:2*radius,height:2*radius))
                    ctx.stroke(circle,with:.color(.black.opacity(0.65)),lineWidth:3)
                    ctx.stroke(circle,with:.color(.white),lineWidth:1.4)
                }
                func line(_ a: CGPoint,_ b: CGPoint) {
                    var path = Path()
                    path.move(to:a); path.addLine(to:b)
                    ctx.stroke(path,with:.color(.white),style:StrokeStyle(lineWidth:1,dash:[4,3]))
                }
                if state.repairing, let fix = state.spot ?? state.edit.fixes.last {
                    let a = pt(fix.target), b = pt(fix.sample), radius = CGFloat(fix.size)*unit
                    line(a,b); ring(a,radius); ring(b,radius)
                    let point = Path(ellipseIn:CGRect(x:b.x-4,y:b.y-4,width:8,height:8))
                    ctx.fill(point,with:.color(.gold))
                    ctx.stroke(point,with:.color(.black.opacity(0.6)),lineWidth:1)
                } else if state.overlay,let layer = state.layer {
                    if layer.kind == .linear {
                        line(pt(layer.center),pt(layer.end))
                        ring(pt(layer.center),6); ring(pt(layer.end),4)
                    } else if layer.kind == .radial {
                        ring(pt(layer.center),CGFloat(layer.radius)*unit); ring(pt(layer.center),4)
                    }
                    if let stroke = state.pending, let start = stroke.points.first {
                        var path = Path()
                        path.move(to:pt(start))
                        for p in stroke.points { path.addLine(to:pt(p)) }
                        ctx.stroke(path,with:.color(stroke.erase ? .white.opacity(0.55) : .red.opacity(0.6)),
                                   style:StrokeStyle(lineWidth:unit*CGFloat(stroke.width),lineCap:.round,lineJoin:.round))
                    }
                }
            }
        }
        .task(id:state.layer) {
            guard let mask = state.layer else { bitmap = nil; return }
            let scale = 540/max(1,size.width,size.height)
            let w = max(1,Int(size.width*scale)), h = max(1,Int(size.height*scale))
            let result = await Task.detached { try? mask.raster(width:w,height:h) }.value
            if !Task.isCancelled { bitmap = result }
        }
        .allowsHitTesting(false)
    }
}
