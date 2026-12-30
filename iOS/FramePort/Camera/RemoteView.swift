import SwiftUI

struct RemoteView: View {
    @EnvironmentObject private var routes: Routes
    @EnvironmentObject private var camera: CameraStore
    @EnvironmentObject private var library: Library
    @State private var showGrid = true
    @State private var configuring = false
    @State private var countdown = 0
    @State private var shots = 1
    @State private var interval = 5
    @State private var operation: Task<Void, Never>?
    @State private var progress: String?
    @State private var selected: CameraSetting?
    @State private var confirmMultiple = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 17) {
                HStack {
                    Text("遥控拍摄").font(.title2.bold())
                    Spacer()
                    if camera.online {
                        RoundButton(symbol: "grid", label: "九宫格", accent: showGrid) { showGrid.toggle() }
                        RoundButton(symbol: "timer", label: "定时拍摄", accent: countdown > 0 || shots > 1) { configuring = true }
                            .disabled(operation != nil)
                    }
                }.frame(minHeight: 44)
                if let info = camera.info {
                    HStack {
                        Text(info.model).font(.subheadline)
                        Spacer()
                        Button { routes.panel = .auto } label: {
                            Label(camera.auto ? "自动传图中" : "边拍边传", systemImage: "bolt").font(.footnote)
                        }
                    }
                    ZStack {
                        Color.black
                        if let image = camera.frame {
                            Image(uiImage: image).resizable().scaledToFit()
                        } else if camera.live { ProgressView() }
                        else {
                            VStack(spacing: 10) {
                                Image(systemName: "viewfinder").font(.largeTitle).foregroundStyle(Color.subtle)
                                Text(info.live ? "点此开启实时取景" : "当前会话未开放实时取景").smallCaption()
                            }
                        }
                        if camera.frame != nil && showGrid {
                            Canvas { ctx, size in
                                var grid = Path()
                                for i in [1.0 / 3, 2.0 / 3] {
                                    grid.move(to: CGPoint(x: i * size.width, y: 0))
                                    grid.addLine(to: CGPoint(x: i * size.width, y: size.height))
                                    grid.move(to: CGPoint(x: 0, y: i * size.height))
                                    grid.addLine(to: CGPoint(x: size.width, y: i * size.height))
                                }
                                ctx.stroke(grid, with: .color(.white.opacity(0.48)), lineWidth: 0.6)
                            }
                        }
                        if let progress {
                            Text(progress).font(.headline.monospacedDigit()).padding(10).background(.black.opacity(0.65), in: Capsule())
                        }
                    }.aspectRatio(1.5, contentMode: .fit).clipShape(.rect(cornerRadius: 16))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if !camera.live { camera.startLive() }
                        }
                        .accessibilityLabel("相机取景画面")
                    HStack {
                        Button(camera.live ? "结束取景" : "开启取景") {
                            if camera.live { camera.stopLive() } else { camera.startLive() }
                        }.disabled(!info.live)
                        Spacer()
                        if camera.simulated { Text("样片模拟").smallCaption() }
                        Spacer()
                        Button("自动对焦") { camera.focus() }.disabled(!info.operations.contains(0x90C1) || camera.simulated)
                    }.font(.subheadline)
                    HStack {
                        Text("拍摄参数").font(.headline)
                        Spacer()
                        if camera.parametersBusy { ProgressView().controlSize(.small) }
                        Button { Task { await camera.readSettings() } } label: { Image(systemName: "arrow.clockwise").frame(width: 36, height: 36) }
                            .disabled(camera.parametersBusy).accessibilityLabel("刷新参数")
                    }
                    if camera.settings.isEmpty && !camera.parametersBusy {
                        Text("当前连接未开放机身参数。请检查拍摄模式，切换到 M 档后刷新。").smallCaption()
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 3), spacing: 9) {
                        ForEach(camera.settings) { setting in
                            let editable = setting.writable && info.operations.contains(0x1016)
                            Button { selected = setting } label: {
                                VStack(spacing: 7) {
                                    HStack(spacing: 4) {
                                        Text(setting.label)
                                        if !editable { Image(systemName: "lock.fill").font(.caption2) }
                                    }.font(.caption).foregroundStyle(Color.subtle)
                                    Text(setting.format(setting.current)).font(.system(size: 17, weight: .semibold, design: .rounded))
                                        .lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(editable ? Color.gold : .white)
                                }.frame(maxWidth: .infinity, minHeight: 72).panel(radius: 13)
                            }.disabled(!editable || camera.parametersBusy || operation != nil)
                            .accessibilityIdentifier("setting-\(setting.label)")
                        }
                    }
                    HStack {
                        Text(countdown == 0 ? "即时" : "延时 \(countdown)s").frame(maxWidth: .infinity)
                        Button {
                            if operation != nil { cancel() }
                            else if shots > 1 && !camera.simulated { confirmMultiple = true }
                            else { capture() }
                        } label: {
                            ZStack {
                                Circle().stroke(.white, lineWidth: 3).frame(width: 75, height: 75)
                                if operation == nil { Circle().fill(Color.gold).frame(width: 61, height: 61) }
                                else { RoundedRectangle(cornerRadius: 7).fill(Color.red).frame(width: 32, height: 32) }
                            }
                        }.disabled(!info.canShoot).opacity(info.canShoot ? 1 : 0.4)
                            .accessibilityLabel(operation == nil ? "拍摄" : "停止拍摄")
                        Text(shots == 1 ? "单张" : "\(shots) 张").frame(maxWidth: .infinity)
                    }.font(.subheadline).foregroundStyle(Color.subtle)
                    if !info.canShoot { Text("当前连接未开放遥控快门").smallCaption() }
                } else {
                    EmptyPanel(symbol: "viewfinder", title: "把 iPhone 变成取景器", message: "连接后可以取景、调整相机开放的参数，也可以设置倒计时与间隔拍摄。", actionTitle: "连接相机") { routes.quickConnect(camera) }
                        .padding(.top, 75)
                }
            }.padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 20)
        }
        .sheet(isPresented: $configuring) {
            NavigationStack {
                Form {
                    Picker("倒计时", selection: $countdown) {
                        Text("关闭").tag(0)
                        ForEach([2, 5, 10], id: \.self) { Text("\($0) 秒") }
                    }
                    Stepper("拍摄 \(shots) 张", value: $shots, in: 1...30)
                    if shots > 1 { Stepper("每张间隔 \(interval) 秒", value: $interval, in: 2...120) }
                    Text("拍摄时保持本页在前台。停止只取消尚未发出的快门指令。").smallCaption()
                }.navigationTitle("定时拍摄").navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("完成") { configuring = false } }
            }.presentationDetents([.medium])
        }
        .sheet(item: $selected) { setting in
            NavigationStack {
                List(setting.values, id: \.self) { value in
                    Button {
                        selected = nil
                        camera.change(setting, to: value)
                    } label: {
                        HStack {
                            Text(setting.format(value)).foregroundStyle(.white)
                            Spacer()
                            if value == setting.current { Image(systemName: "checkmark") }
                        }
                    }
                }
                .navigationTitle(setting.label).navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("取消") { selected = nil } }
            }.presentationDetents([.medium, .large])
        }
        .confirmationDialog("将间隔 \(interval) 秒拍摄 \(shots) 张照片", isPresented: $confirmMultiple, titleVisibility: .visible) {
            Button("开始拍摄") { capture() }
        }
        .alert("遥控提示", isPresented: .showing($camera.remoteError)) { Button("好") {} } message: { Text(camera.remoteError ?? "") }
        .onDisappear { cancel(); camera.stopLive() }
        .onChange(of: phase) { _, state in if state != .active { cancel() } }
        .onChange(of: camera.online) { _, online in if !online { cancel() } }
    }

    private func cancel() { operation?.cancel() }

    private func capture() {
        guard operation == nil else { return }
        operation = Task {
            defer { operation = nil; progress = nil }
            do {
                for i in 1...shots {
                    let wait = i == 1 ? countdown : interval
                    for n in (0..<wait).reversed() {
                        progress = "\(n + 1) s   ·   \(i)/\(shots)"
                        try await Task.sleep(for: .seconds(1))
                    }
                    try Task.checkCancellation()
                    progress = "拍摄中  \(i) / \(shots)"
                    try await camera.shoot()
                }
                if !camera.auto {
                    try await Task.sleep(for: .milliseconds(600))
                    camera.refresh()
                }
                library.toast(camera.simulated ? "已生成演示照片" : "机身已接受快门指令，请在相册确认照片")
            } catch is CancellationError { }
            catch { camera.remoteError = error.localizedDescription }
        }
    }
}
