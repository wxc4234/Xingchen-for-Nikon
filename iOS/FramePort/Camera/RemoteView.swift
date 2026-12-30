import SwiftUI

struct RemoteView: View {
    @EnvironmentObject private var routes: Routes
    @EnvironmentObject private var camera: CameraStore
    @EnvironmentObject private var library: Library
    @State private var showGrid = true
    @State private var configuring = false
    @State private var histogram = false
    @State private var review = false
    @State private var showing: CaptureReview?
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
                        RoundButton(symbol:"chart.bar.fill",label:"实时直方图",accent:histogram) { histogram.toggle() }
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
                    LivePreview(grid:showGrid,histogram:histogram,busy:progress)
                        .aspectRatio(1.5,contentMode:.fit).clipShape(.rect(cornerRadius:16))
                        .overlay(alignment:.bottomTrailing) {
                            if review,let capture = camera.recentCapture {
                                Button { showing = capture } label: {
                                    Image(uiImage:capture.image).resizable().scaledToFill()
                                        .frame(width:55,height:55).clipped()
                                        .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(Color.gold,lineWidth:2))
                                        .clipShape(RoundedRectangle(cornerRadius:8))
                                }.padding(8).accessibilityLabel("回看新照片")
                            }
                        }
                    HStack {
                        Button(camera.live ? "结束取景" : "开启取景") {
                            if camera.live { camera.stopLive() } else { camera.startLive() }
                        }.disabled(!info.live)
                        Spacer()
                        if camera.live && camera.focusArea != nil && info.operations.contains(0x9205) {
                            Text(camera.simulated ? "模拟 · 点按对焦" : "点按对焦").smallCaption()
                        } else if camera.simulated { Text("样片模拟").smallCaption() }
                        Spacer()
                        Button("自动对焦") { camera.focus() }.disabled(!info.operations.contains(0x90C1) || operation != nil)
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
                    HStack {
                        Button(countdown==10 && shots==3 && interval==2 ? "退出合影" : "合影 · 10 秒后拍 3 张") {
                            if countdown==10 && shots==3 && interval==2 { countdown=0;shots=1;interval=5 }
                            else { countdown=10;shots=3;interval=2;review=true }
                        }.foregroundStyle(Color.gold)
                        Spacer()
                        Toggle("拍后回看",isOn:$review).fixedSize()
                    }.font(.footnote).disabled(operation != nil)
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
        .sheet(item:$showing) { capture in
            NavigationStack {
                VStack(spacing:16) {
                    Image(uiImage:capture.image).resizable().scaledToFit()
                    Text(capture.photo.name).font(.headline)
                    Text("相机新增文件的缩略图 · 请在原片中确认细节").smallCaption()
                    Button("传入这张原片") {
                        showing = nil
                        camera.enqueue([capture.photo])
                    }.buttonStyle(GoldButton()).disabled(!camera.online)
                }.padding().navigationTitle("拍后回看").navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("完成") { showing = nil } }
            }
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
        .onDisappear { cancel(); camera.stopLive(); camera.resetCapture() }
        .onChange(of: phase) { _, state in if state != .active { cancel(); camera.resetCapture() } }
        .onChange(of: camera.online) { _, online in if !online { cancel(); showing = nil } }
    }

    private func cancel() { operation?.cancel() }

    private func capture() {
        guard operation == nil else { return }
        operation = Task {
            camera.preparingShots(true)
            defer { operation = nil; progress = nil; camera.preparingShots(false) }
            do {
                var reviewing = false
                for i in 1...shots {
                    let wait = i == 1 ? countdown : interval
                    for n in (0..<wait).reversed() {
                        progress = "\(n + 1) s   ·   \(i)/\(shots)"
                        try await Task.sleep(for: .seconds(1))
                    }
                    try Task.checkCancellation()
                    progress = "拍摄中  \(i) / \(shots)"
                    reviewing = try await camera.shoot(review:review && i==shots)
                }
                if !camera.auto {
                    try await Task.sleep(for: .milliseconds(600))
                    camera.refresh()
                }
                if review && !reviewing {
                    library.toast("机身已接受快门指令，暂不能回看，请在相机相册确认")
                } else {
                    library.toast(camera.simulated ? "已生成演示照片" : "机身已接受快门指令，请在相册确认照片")
                }
            } catch is CancellationError { }
            catch { camera.remoteError = error.localizedDescription }
        }
    }
}
