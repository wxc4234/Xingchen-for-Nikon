import SwiftUI

struct StudioSlider: View {
    var title: String
    @Binding var value: Int
    var range: ClosedRange<Int> = -100...100
    @Binding var dragging: Bool
    var reset = 0
    var ev = false

    var body: some View {
        HStack(spacing: 8) {
            Text(title).frame(minWidth: 42, alignment: .leading)
            Slider(value: Binding(get: { Double(value) }, set: { value = Int($0.rounded()) }),
                in: Double(range.lowerBound)...Double(max(range.lowerBound+1, range.upperBound)), step: 1) { moving in
                    dragging = moving
                }
                .disabled(range.lowerBound == range.upperBound)
                .accessibilityLabel(title)
            Button { value = reset } label: {
                Text(ev ? String(format: "%+.2f", Double(value)/100) : String(value))
                    .monospacedDigit().foregroundStyle(Color.gold).frame(minWidth: 42, minHeight: 34, alignment: .trailing)
            }.accessibilityLabel("重置\(title)")
        }.font(.system(size: 13, weight: .medium)).frame(minHeight: 36)
    }
}

struct StudioPicker: View {
    var titles: [String]
    @Binding var index: Int
    var body: some View {
        Picker("",selection: $index) {
            ForEach(titles.indices, id: \.self) { i in Text(titles[i]).tag(i) }
        }.pickerStyle(.segmented)
    }
}

struct ProControls: View {
    @Binding var pro: ProColor
    @Binding var group: Int
    @Binding var color: Int
    @Binding var dragging: Bool
    @State private var channel = 0
    @State private var grade = 1
    @State private var knot: Int?
    @State private var handle = 1
    private var offset: Int { 24 + 3 * channel }

    var body: some View {
        VStack(spacing: 6) {
            StudioPicker(titles:["HSL","RGB 曲线","色彩分级","明暗细节"],index:$group)
            switch group {
            case 0:
                HStack(spacing: 0) {
                    ForEach(ProColor.names.indices,id:\.self) { i in
                        Button { color = i } label: {
                            Circle().fill(Color(hue: ProColor.anchors[i]/360, saturation: 0.83, brightness: 1))
                                .frame(width: 22, height: 22)
                                .overlay(Circle().stroke(i == color ? Color.white : .clear, lineWidth: 2).padding(-3))
                                .frame(maxWidth: .infinity,minHeight: 36)
                        }.accessibilityLabel(ProColor.names[i]+"色")
                    }
                }
                parameter("色相", color*3)
                parameter("饱和度", color*3+1)
                parameter("明度", color*3+2)
                HStack {
                    Text("点按照片取色").foregroundStyle(Color.subtle)
                    Spacer()
                    Button("还原\(ProColor.names[color])色") { for i in 0..<3 { pro[color*3+i] = 0 } }
                }.font(.footnote)
            case 1:
                StudioPicker(titles:ProColor.channels,index:$channel)
                curve.frame(height:112)
                HStack {
                    Text("拖动控制点 · 双击还原").foregroundStyle(Color.subtle)
                    Spacer()
                    Text(["暗部","中调","亮部"][handle] + "  \(pro[offset+handle])").monospacedDigit()
                }.font(.footnote)
            case 2:
                StudioPicker(titles:ProColor.grades,index:$grade)
                LinearGradient(colors:(0...12).map { Color(hue:Double($0)/12,saturation:0.82,brightness:1) },
                               startPoint:.leading,endPoint:.trailing).frame(height:5).clipShape(Capsule()).padding(.top,4)
                parameter("色相", 36+grade*2)
                parameter("饱和度", 37+grade*2)
                parameter("平衡", 42)
                Toggle("保护肤色",isOn:Binding(get:{ pro[47]==0 },set:{ pro[47] = $0 ? 0 : 1 })).font(.subheadline)
            default:
                parameter("去朦胧",43)
                parameter("黑场",44)
                parameter("白场",45)
                parameter("纹理",46)
            }
        }
    }

    private func parameter(_ title: String, _ index: Int) -> some View {
        StudioSlider(title:title,value:Binding(get:{ pro[index] }, set:{ pro[index]=$0 }),
                     range:pro.bounds(index),dragging:$dragging)
    }

    private var curve: some View {
        GeometryReader { geo in
            let w = max(1,geo.size.width), h = max(1,geo.size.height)
            let line = [Color.gold,.red,.green,.blue][channel]
            let points = (0..<3).map { i in
                CGPoint(x:w*CGFloat(i+1)/4,y:h*(1-CGFloat((i+1)*25+pro[offset+i])/100))
            }
            ZStack {
                Rectangle().fill(Color.tile)
                Path { path in
                    for i in 1...3 {
                        let f = CGFloat(i)/4
                        path.move(to:CGPoint(x:f*w,y:0))
                        path.addLine(to:CGPoint(x:f*w,y:h))
                        path.move(to:CGPoint(x:0,y:f*h))
                        path.addLine(to:CGPoint(x:w,y:f*h))
                    }
                    path.move(to:CGPoint(x:0,y:h))
                    path.addLine(to:CGPoint(x:w,y:0))
                }.stroke(.white.opacity(0.2),lineWidth:1)
                Path { path in
                    path.move(to:CGPoint(x:0,y:h))
                    for point in points { path.addLine(to:point) }
                    path.addLine(to:CGPoint(x:w,y:0))
                }.stroke(line,lineWidth:2)
                ForEach(0..<3,id:\.self) { i in
                    Circle().fill(handle == i ? line : Color.white)
                        .overlay(Circle().stroke(.white,lineWidth:1)).frame(width:14,height:14)
                        .position(points[i])
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:2).onChanged { move in
                let i = knot ?? max(0,min(2,Int((move.startLocation.x/w*4).rounded())-1))
                handle = i
                knot = i
                dragging = true
                pro[offset+i] = Int(((1-move.location.y/h)*100).rounded())-25*(i+1)
            }.onEnded { _ in knot = nil; dragging = false })
            .onTapGesture(count:2) { point in
                let i = max(0,min(2,Int((point.x/w*4).rounded())-1))
                handle = i
                pro[offset+i] = 0
            }
            .accessibilityElement(children:.ignore)
            .accessibilityLabel("曲线控制点")
            .accessibilityAdjustableAction { direction in
                pro[offset+handle] += direction == .increment ? 1 : -1
            }
        }.padding(.horizontal,6)
    }
}
