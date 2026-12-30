import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var camera: CameraStore
    @EnvironmentObject private var routes: Routes
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var ble: BluetoothLink

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                HStack(spacing: 7) {
                    Image(systemName: "camera.aperture").font(.system(size: 27, weight: .bold)).foregroundStyle(Color.gold)
                    Text("\(Brand.name)").font(.system(size: 25, weight: .bold))
                    Text("XINGCHEN").font(.system(size: 10, weight: .semibold)).tracking(1.4)
                        .foregroundStyle(Color.subtle).padding(.top, 7)
                    Spacer()
                    TransferButton()
                    RoundButton(symbol: "gearshape", label: "设置与帮助") { routes.panel = .help }
                }.padding(.vertical, 14)

                hero
                HStack(spacing: 10) {
                    shortcut("photo.on.rectangle.angled", "相机选片") { routes.tab = .card }
                    shortcut("viewfinder", "遥控拍摄") { routes.tab = .remote }
                    shortcut(camera.auto ? "bolt.fill" : "bolt", "边拍边传") { routes.panel = .auto }
                }.padding(.top, 12)

                SectionTitle(title: library.shots.isEmpty ? "调色样片" : "最近照片") {
                    Button { routes.showSources = true } label: {
                        Label("导入照片", systemImage: "plus").padding(.vertical, 9)
                    }.disabled(library.progress != nil)
                }.padding(.top, 23).padding(.bottom, 8)
                HStack(spacing: 9) {
                    if library.shots.isEmpty {
                        ForEach(Demo.allCases) { demo in
                            Button { library.demo(demo) } label: {
                                SampleTile(sample: demo).aspectRatio(0.67, contentMode: .fit).clipShape(.rect(cornerRadius: 14))
                            }.accessibilityLabel("编辑样片" + demo.rawValue)
                        }
                    } else {
                        ForEach(library.shots.prefix(3)) { shot in
                            Button { library.editor = shot } label: {
                                PhotoTile(shot: shot).aspectRatio(0.78, contentMode: .fit).clipShape(.rect(cornerRadius: 14))
                            }.accessibilityLabel("编辑" + shot.name)
                        }
                        ForEach(0..<max(0, 3 - library.shots.count), id: \.self) { i in
                            if i == 0 {
                                Button { routes.showSources = true } label: {
                                    Color.panel.aspectRatio(0.78, contentMode: .fit)
                                        .overlay { Image(systemName: "plus").font(.title2).foregroundStyle(Color.subtle) }
                                        .clipShape(.rect(cornerRadius: 14))
                                }.accessibilityLabel("继续导入")
                            } else {
                                Color.clear.aspectRatio(0.78, contentMode: .fit)
                            }
                        }
                    }
                }
                if library.shots.isEmpty {
                    Text("轻点样片试调色，或从手机导入你的照片").smallCaption().padding(.top, 14)
                } else {
                    Button("查看图库  ·  \(library.shots.count) 张  ›") { routes.tab = .library }
                        .font(.footnote).foregroundStyle(Color.subtle).padding(.top, 14)
                }
                if let message = camera.message {
                    Button { routes.connect() } label: {
                        Label(message, systemImage: "exclamationmark.circle").font(.footnote).padding()
                    }
                }
            }.padding(.horizontal, 18).padding(.bottom, 22)
        }
    }

    private var hero: some View {
        VStack(spacing: 0) {
            HStack {
                HStack(spacing: 7) {
                    Circle().fill(camera.online ? Color.green : Color.subtle).frame(width: 7, height: 7)
                    Text(camera.simulated ? "演示模式" : camera.online ? "已连接" : camera.connecting ? "连接中" : "未连接")
                }.font(.system(size: 12, weight: .medium)).padding(.horizontal, 11)
                    .padding(.vertical, 7).background(.black.opacity(0.38), in: Capsule())
                Spacer()
                if let battery = camera.battery {
                    Label(battery, systemImage: "battery.75percent").font(.caption.monospacedDigit())
                }
                Button { routes.panel = .bluetooth } label: {
                    BluetoothGlyph().stroke(style: StrokeStyle(lineWidth: 1.7, lineJoin: .round))
                        .frame(width: 12, height: 19).frame(width: 40, height: 40)
                        .foregroundStyle(ble.connected == nil ? Color.subtle : Color.gold)
                }.accessibilityLabel("蓝牙连接")
                Button { routes.connect() } label: {
                    Image(systemName: "wifi").font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(camera.online && !camera.simulated ? Color.gold : Color.subtle).frame(width: 34, height: 40)
                }.accessibilityLabel("Wi-Fi 连接")
            }
            ZStack {
                Dial().frame(height: 165).opacity(0.72).accessibilityHidden(true)
                Image(uiImage: Bundled.camera).resizable().scaledToFit().frame(height: 158)
                    .shadow(color: Color.black.opacity(0.64), radius: 12, y: 12)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 5)
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(camera.simulated ? "Nikon Z50II" : camera.info?.model ?? "Nikon Z50II")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.68)
                    Text(camera.simulated ? "使用内置样片" : camera.online ? (camera.usingRouter ? "路由器 · STA" : "Wi-Fi 已连接") : camera.quickRouter ? "已记住路由器连接" : camera.savedSSID != nil ? "已记住相机 Wi-Fi" : ble.connected != nil ? "蓝牙已连 · 等待 Wi-Fi" : "Wi-Fi  ·  蓝牙")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.subtle)
                }
                Spacer(minLength: 0)
                Button { if camera.online { routes.tab = .card } else { routes.quickConnect(camera) } } label: {
                    HStack(spacing: 7) {
                        Image(systemName: camera.online ? "sdcard" : "link")
                        Text(camera.online ? "选片传图" : camera.connecting ? "查看连接" : camera.hasQuickConnect ? "一键连接" : "连接相机")
                    }
                }.buttonStyle(GoldButton(compact: true)).accessibilityIdentifier("connect-camera")
            }.padding(.top, 12)
        }
        .padding(.horizontal, 19).padding(.top, 12).padding(.bottom, 21)
        .background(
            RadialGradient(colors: [Color(red: 0.29, green: 0.275, blue: 0.235), Color(white: 0.15), Color.panel],
                           center: UnitPoint(x: 0.57, y: 0.37), startRadius: 5, endRadius: 225)
        )
        .clipShape(.rect(cornerRadius: 26, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(.white.opacity(0.09)) }
    }

    private func shortcut(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 11) {
                Image(systemName: symbol).font(.system(size: 22, weight: .medium)).frame(height: 25).foregroundStyle(Color.gold)
                Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
            }.frame(maxWidth: .infinity, minHeight: 94).panel(radius: 18)
        }
    }
}

private struct Dial: View {
    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = min(size.width / 2 - 5, 152)
            for tick in -14...14 {
                for side in [-1.0, 1.0] {
                    let angle = Double(tick) * .pi / 80
                    let length: Double = tick == 0 ? 13 : tick % 5 == 0 ? 9 : 4
                    var mark = Path()
                    mark.move(to: .init(x: center.x + side * r * cos(angle), y: center.y + r * sin(angle)))
                    mark.addLine(to: .init(x: center.x + side * (r - length) * cos(angle), y: center.y + (r - length) * sin(angle)))
                    context.stroke(mark, with: .color(tick == 0 ? .gold : .white.opacity(tick % 5 == 0 ? 0.45 : 0.22)), lineWidth: tick == 0 ? 2 : 1)
                }
            }
        }
    }
}

private struct BluetoothGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: 4))
        p.addLine(to: CGPoint(x: rect.maxX, y: 14))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.midX, y: 0))
        p.addLine(to: CGPoint(x: rect.maxX, y: 5))
        p.addLine(to: CGPoint(x: 0, y: 15))
        return p
    }
}
