import SwiftUI
import PhotosUI

struct ConnectView: View {
    @EnvironmentObject private var camera: CameraStore
    @EnvironmentObject private var ble: BluetoothLink
    @Environment(\.dismiss) private var dismiss
    private enum Mode { case direct, router, bluetooth }
    @State private var mode: Mode
    @State private var routerIP = ""
    @State private var directIP = "192.168.1.1"
    @State private var opened = false
    @State private var advanced = false
    @State private var confirm = false
    @Environment(\.scenePhase) private var phase
    @State private var editingNetwork = false
    @State private var returnFromSettings = false
    #if HOTSPOT
    @State private var draft = CameraNetworkDraft()
    @State private var scanning = false
    @State private var picture: PhotosPickerItem?
    @State private var reading = false
    @State private var reveal = false
    @State private var remember = true
    @State private var forget = false
    @State private var scanIssue: String?
    #endif

    init(useBluetooth: Bool) { _mode = State(initialValue: useBluetooth ? .bluetooth : .direct) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Picker("连接方式", selection: $mode) {
                        Text("相机直连 AP").tag(Mode.direct)
                        Text("路由器 STA").tag(Mode.router)
                        Text("蓝牙发现").tag(Mode.bluetooth)
                    }.pickerStyle(.segmented).disabled(camera.connecting)
                    if mode == .bluetooth { discovery } else { wifi }
                }.padding(20)
            }.scrollDismissesKeyboard(.interactively).background(Color.ink)
            .navigationTitle("连接相机").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }
        .onAppear {
            guard !opened else { return }
            opened = true
            routerIP = camera.suggestedRouter
            directIP = camera.hotspotAddress
            if mode != .bluetooth && (camera.usingRouter || (!camera.connecting && !camera.online && camera.quickRouter)) { mode = .router }
        }
        .onChange(of: mode) { _, _ in
            returnFromSettings = false
            #if HOTSPOT
            reveal = false
            #endif
        }
        .onDisappear { ble.stopSearch() }
        .onChange(of: camera.online) { _, value in if value { dismiss() } }
        .onChange(of: camera.usingRouter) { _, router in
            if camera.connecting { mode = router ? .router : .direct }
        }
        #if HOTSPOT
        .fullScreenCover(isPresented: $scanning) {
            CameraNetworkScanner { accept($0) }
        }
        .task(id: picture) { if let picture { await read(picture) } }
        .confirmationDialog("移除星辰记住的相机密码和配置的热点？照片与传输记录会保留。", isPresented: $forget, titleVisibility: .visible) {
            Button("忘记网络", role: .destructive) { camera.forgetNetwork() }
        }
        #endif
        .onChange(of: phase) { _, state in
            #if HOTSPOT
            if state != .active { reveal = false }
            if scanning || reading || editingNetwork || camera.savedSSID != nil { return }
            #endif
            if state == .background { returnFromSettings = mode == .direct && !camera.connecting && !camera.online && !camera.canRestoreLink }
            if state == .active && returnFromSettings {
                returnFromSettings = false
                if !camera.connecting && !camera.online { connectDirect() }
            }
        }
        .confirmationDialog("断开后传输将暂停，重新连接后可继续。", isPresented: $confirm, titleVisibility: .visible) {
            Button("断开连接", role: .destructive) { camera.disconnect() }
        }
    }

    @ViewBuilder private var wifi: some View {
        if let info = camera.info {
            Label(info.model, systemImage: "checkmark.circle.fill").font(.title2.bold()).foregroundStyle(Color.gold)
            Text(camera.simulated ? "演示相机 · 不会操作真实设备" : "固件 \(info.version) · \(camera.host)").smallCaption()
            if let time = camera.connectionTime {
                VStack(spacing: 12) {
                    LabeledContent("连接方式", value: camera.usingRouter ? "路由器 · STA" : "Wi-Fi 直连")
                    LabeledContent("发起到连上", value: time)
                    if let preview = camera.previewTime { LabeledContent("连上到首张预览", value: preview) }
                    if let rate = camera.transferRate ?? camera.lastTransferRate {
                        LabeledContent(camera.downloading ? "当前接收速度" : "上张接收速度", value: rate)
                    }
                }.font(.subheadline).monospacedDigit().padding(18).panel()
            }
            if !camera.simulated && camera.hasQuickConnect {
                Toggle("打开星辰时自动连接", isOn: $camera.connectOnLaunch).tint(.gold)
            }
            Button("断开连接", role: .destructive) { confirm = true }.buttonStyle(.bordered)
            if !camera.simulated && !camera.usingRouter { standbyGuide }
        } else if camera.connecting {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    ProgressView().tint(.gold)
                    Text(camera.reconnecting ? "正在恢复连接" : "正在连接 Z50II").font(.headline)
                }
                Text(camera.message ?? "请稍候").font(.subheadline).lineSpacing(5)
                if camera.waitingForWiFi {
                    Text(camera.usingRouter ? "请保持手机和相机连接同一个路由器。可以半按快门唤醒机身后立即重试。" : "星辰会在前台等待最多 2 分钟。相机亮屏后，如果手机没有自动连上，可以立即重试。").smallCaption()
                    Button("已唤醒，立即重试") { camera.retryAfterWake() }.buttonStyle(GoldButton())
                }
                Button("取消连接") { camera.disconnect(abrupt: true) }.buttonStyle(.bordered)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(18).panel()
            if !camera.usingRouter { standbyGuide }
        } else {
            if let message = camera.message {
                VStack(alignment: .leading, spacing: 10) {
                    Label(message, systemImage: "exclamationmark.circle").foregroundStyle(Color.orange)
                    if camera.canRestoreLink {
                        Button("重新连接并恢复传图") { camera.retryAfterWake() }.buttonStyle(GoldButton())
                    }
                    Button("检查星辰的本地网络权限") { openSettings() }
                }.font(.footnote).lineSpacing(4).padding(16).panel()
            }
            if mode == .router {
                routerForm
            } else {
                #if HOTSPOT
                if let name = camera.savedSSID, !editingNetwork {
                    VStack(alignment: .leading, spacing: 14) {
                        Label("上次连接的相机", systemImage: "wifi").font(.headline)
                        Text(name).font(.title3.weight(.semibold)).lineLimit(2).privacySensitive()
                        Button("一键连接") { camera.connectSaved() }.buttonStyle(GoldButton()).accessibilityIdentifier("saved-wifi")
                        HStack {
                            Button("换相机或修改密码") { edit(ssid: name) }
                            Spacer()
                            Button("忘记网络", role: .destructive) { forget = true }
                        }.font(.subheadline)
                    }.padding(18).panel()
                } else if editingNetwork {
                    networkForm
                } else {
                    VStack(alignment: .leading, spacing: 15) {
                        Text("首次连接 Z50II").font(.title2.bold())
                        step("1", "打开「Wi-Fi 始终开启」", "机身网络菜单 → 连接至智能设备 → Wi-Fi 连接（AP mode）。设为 ON 后，待机时半按快门即可恢复热点。")
                        step("2", "扫描网络名和密码", "在「当前设定」或「建立 Wi-Fi 连接」里查看。直接扫两行文字，无需二维码。")
                        scanActions
                    }.padding(18).panel()
                }
                if let scanIssue, !editingNetwork { Text(scanIssue).smallCaption() }
                #else
                step("1", "开启相机热点", "网络菜单 → 连接至智能设备 → Wi-Fi 连接（AP mode）→ 建立 Wi-Fi 连接。")
                step("2", "加入相机 Wi-Fi", "当前签名不支持在应用内加入。请用 iPhone 的无线局域网设置加入，回到星辰会自动连接。")
                #endif
                if !editingNetwork {
                    Button { connectDirect() } label: {
                        Label("已连相机 Wi-Fi，直接连接", systemImage: "wifi")
                            .font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.bordered).accessibilityIdentifier("current-wifi")
                }
                standbyGuide
                if !editingNetwork { directAddress }
            }
            Divider()
            Button { camera.connect(demo: true) } label: {
                HStack {
                    Image(systemName: "play.circle").font(.title2)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("没带相机？体验演示相机").font(.subheadline.bold())
                        Text("用内置样片练习选片、传图和遥控").smallCaption()
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote)
                }
            }.accessibilityIdentifier("demo-camera")
        }
    }

    private var routerForm: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("同一 Wi-Fi · STA").font(.title2.bold())
            Text("适合家里或工作室。iPhone 保持当前网络，不需要在星辰里填写路由器密码。").smallCaption()
            VStack(alignment: .leading, spacing: 12) {
                step("1", "把相机连到路由器", "网络菜单 → 连接至智能设备 → Wi-Fi 连接（STA mode）→ 创建配置文件。选与手机相同的 Wi-Fi，IP 选「自动获得」。")
                step("2", "填相机的 IP 地址", "可在路由器的设备列表中查看。请填写相机的地址，避开网关和手机地址。")
            }
            TextField("例如 192.168.1.23", text: $routerIP)
                .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.decimalPad)
                .padding(14).background(Color.tile, in: RoundedRectangle(cornerRadius: 13))
                .accessibilityIdentifier("router-ip")
            if !routerIP.isEmpty && !CameraAddress.valid(routerIP) {
                Text("请填写局域网内的 IPv4 地址。").font(.footnote).foregroundStyle(Color.orange)
            }
            Button(camera.savedRouter == routerIP ? "连接上次的相机" : "连接并记住地址") {
                camera.connect(router: routerIP)
            }.buttonStyle(GoldButton()).disabled(!CameraAddress.valid(routerIP)).accessibilityIdentifier("router-connect")
            if camera.savedRouter != nil {
                Button("忘记此地址", role: .destructive) { camera.forgetRouter(); routerIP = "" }
            }
            DisclosureGroup("怎样让连接更稳定？") {
                Text("在路由器附近可试 5 GHz。避免会隔离设备的访客网络。若地址经常变化，可在路由器中为相机保留固定的 DHCP 地址。长时间传图可适当调长机身的 c3 待机定时器。").smallCaption().padding(.top, 8)
            }.font(.subheadline)
        }.padding(18).panel()
    }

    private func connectDirect() {
        camera.host = directIP
        camera.connect()
    }

    private var directAddress: some View {
        DisclosureGroup("自定义热点地址", isExpanded: $advanced) {
            HStack {
                TextField("相机 IP", text: $directIP).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                Button("恢复默认") { directIP = "192.168.1.1" }
            }.padding(.top, 8)
        }.font(.subheadline)
    }

    private var standbyGuide: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 16) {
                step("1", "开机自动开启热点", "Z50II 的 C 固件 1.10 起，在「网络菜单 → 连接至智能设备 → Wi-Fi 连接（AP mode）→ Wi-Fi 始终开启」选择 ON。")
                step("2", "传图时延长待机时间", "在「自定义设定菜单 → c3 电源关闭延迟 → 待机定时器」选较长的时间。时间越长越耗电。")
                step("3", "待机后半按快门", "进入待机时机身会停发 Wi-Fi。半按快门重新唤醒，热点恢复后，星辰会在前台尝试续传。")
                Link("检查固件更新（尼康下载中心）", destination: URL(string: "https://downloadcenter.nikonimglib.com/zh-cn/download/fw/605.html")!).font(.subheadline)
                Link("查看尼康官方说明", destination: URL(string: "https://onlinemanual.nikonimglib.com/z50II/zh-cn/80-06.html")!)
                    .font(.subheadline)
            }.padding(.top, 14)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Label("黑屏后热点消失？", systemImage: "bolt.horizontal.circle").font(.headline)
                Text("C 固件 1.10 起支持自动开热点。点此查看待机和固件设置。").smallCaption().multilineTextAlignment(.leading)
            }
        }.padding(16).panel().accessibilityIdentifier("standby-guide")
    }

    #if HOTSPOT
    @ViewBuilder private var scanActions: some View {
        Button { scanning = true } label: {
            Label("扫描机身屏幕", systemImage: "viewfinder")
        }.buttonStyle(GoldButton()).accessibilityIdentifier("scan-wifi")
        HStack {
            PhotosPicker(selection: $picture, matching: .images) {
                Label("从照片识别", systemImage: "photo")
            }
            Spacer()
            Button("手动填写") { edit() }.accessibilityIdentifier("manual-wifi")
        }.font(.subheadline).frame(minHeight: 35)
        if reading { ProgressView("正在本机识别…").font(.footnote) }
    }

    private var networkForm: some View {
        let profile = CameraNetwork(ssid: draft.ssid, password: draft.password, address: directIP)
        return VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("核对相机网络").font(.headline)
                Spacer()
                Button("返回") { editingNetwork = false; draft = .init(); scanIssue = nil; reveal = false }
            }
            TextField("网络名称（SSID）", text: $draft.ssid).accessibilityIdentifier("camera-ssid")
                .padding(13).background(Color.tile, in: RoundedRectangle(cornerRadius: 12)).privacySensitive()
            HStack {
                if reveal && phase == .active {
                    TextField("Wi-Fi 密码", text: $draft.password)
                } else {
                    SecureField("Wi-Fi 密码", text: $draft.password).textContentType(.password)
                }
                Button { reveal.toggle() } label: { Image(systemName: reveal ? "eye.slash" : "eye").frame(width: 36, height: 30) }
                    .accessibilityLabel(reveal ? "隐藏密码" : "显示密码")
            }.padding(.horizontal, 13).padding(.vertical, 9).background(Color.tile, in: RoundedRectangle(cornerRadius: 12))
                .privacySensitive()
            if let scanIssue { Text(scanIssue).smallCaption() }
            if let problem = profile.validation, !draft.ssid.isEmpty && !draft.password.isEmpty {
                Text(problem).foregroundStyle(Color.orange).font(.footnote)
            }
            directAddress
            Toggle("记住这台相机", isOn: $remember).tint(.gold)
            Text(remember ? "连接成功后密码仅保存在本机钥匙串。请核对 0 和 O、1 和 l，再允许系统加入网络。" : "仅本次加入，切到后台后 iPhone 可能断开热点。").smallCaption()
            Button(remember ? "连接并记住" : "仅本次连接") {
                reveal = false
                camera.connect(network: profile, remember: remember)
            }.buttonStyle(GoldButton()).disabled(profile.validation != nil).accessibilityIdentifier("join-camera")
            HStack {
                Button("重新扫描") { scanning = true }
                Spacer()
                PhotosPicker("从照片识别", selection: $picture, matching: .images)
            }.font(.subheadline)
            if reading { ProgressView("正在本机识别…") }
        }
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .padding(18).panel()
    }

    private func edit(ssid: String = "") {
        draft = CameraNetworkDraft(ssid: ssid)
        editingNetwork = true
        reveal = false
        scanIssue = nil
        if ssid.isEmpty { directIP = "192.168.1.1" }
    }

    private func accept(_ value: CameraNetworkDraft) {
        guard !value.empty else { scanIssue = "未读到网络信息，请拍清网络名和密码，或手动填写。"; return }
        edit()
        draft = value
        if !value.complete { scanIssue = "只读到了部分信息，请对照机身补全。" }
    }

    private func read(_ picture: PhotosPickerItem) async {
        reading = true
        defer { reading = false; self.picture = nil }
        do {
            guard let data = try await picture.loadTransferable(type: Data.self) else { throw CameraWiFiIssue.invalid }
            let draft = try await CameraNetworkDraft.image(data)
            if !Task.isCancelled { accept(draft) }
        } catch {
            if !Task.isCancelled { scanIssue = "暂时无法读取这张照片，请重新选择或手动填写。" }
        }
    }
    #endif

    @ViewBuilder private var discovery: some View {
        Text(ble.connected ?? "附近的相机").font(.title2.bold())
        Text(ble.message).font(.subheadline).lineSpacing(5)
        if let battery = ble.battery { Label("相机电量 \(battery)%", systemImage: "battery.75percent") }
        if ble.connected == nil && ble.connecting == nil {
            if ble.canReconnect && !ble.scanning {
                Button("直连上次的相机") { ble.reconnectLast() }.buttonStyle(.bordered)
            }
            ForEach(ble.devices) { device in
                Button { ble.link(device) } label: {
                    HStack {
                        Image(systemName: "camera")
                        Text(device.name)
                        Spacer()
                        Text("\(device.strength) dBm").smallCaption()
                    }.padding().panel()
                }
            }
            Button(ble.scanning ? "停止搜索" : "搜索尼康相机") {
                if ble.scanning { ble.stopSearch() } else { ble.search() }
            }.buttonStyle(GoldButton())
            Button("检查蓝牙权限") { openSettings() }.font(.subheadline)
        } else {
            Button("继续连接 Wi-Fi") { mode = camera.quickRouter ? .router : .direct; camera.quickConnect() }.buttonStyle(GoldButton())
            Button("断开蓝牙", role: .destructive) { ble.disconnect() }
        }
        Text("蓝牙仅建立低功耗连接，并读取机身公开的设备信息或电量。不执行 SnapBridge 专有配对。传图无需先连蓝牙。")
            .smallCaption().padding().panel()
    }

    private func step(_ number: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number).font(.subheadline.bold()).foregroundStyle(Color.gold)
                .frame(width: 25, height: 25).background(Color.gold.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(.headline)
                Text(detail).smallCaption().fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

}

struct GuideView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var camera: CameraStore
    @EnvironmentObject private var library: Library
    @AppStorage("exportLimit") private var limit = 0
    @AppStorage("stamp") private var stamp = ""

    // 仅读取当前安装版本的到期时间作提示。无法读取时隐藏，避免按安装日猜测有效期。
    private static let expiry: Date? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let bytes = try? Data(contentsOf: url),
              let start = bytes.range(of: Data("<?xml".utf8))?.lowerBound,
              let end = bytes.range(of: Data("</plist>".utf8), in: start..<bytes.endIndex)?.upperBound,
              let data = try? PropertyListSerialization.propertyList(from: Data(bytes[start..<end]), format: nil) as? [String: Any]
        else { return nil }
        return data["ExpirationDate"] as? Date
    }()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("打开星辰时自动连接", isOn: $camera.connectOnLaunch)
                    if camera.canRememberAutoImport {
                        Toggle("连上这台相机后自动接收所选格式", isOn: Binding(get: { camera.rememberAutoImport }, set: camera.rememberAutoImport))
                    }
                } header: { Text("智能连接") } footer: {
                    Text("保存过同一台相机的 AP 和 STA 后，星辰会根据当前网络自动选择。自动连接可能切换 Wi-Fi，手动断开后本次不再自动发起。")
                }
                Section("常用设置") {
                    Picker("边拍边传", selection: $camera.autoFormat) {
                        ForEach(TransferFormat.allCases, id: \.self) { Text($0.autoTitle) }
                    }
                    Picker("默认导出长边", selection: $limit) {
                        Text("原尺寸").tag(0)
                        ForEach([4096, 2048, 1080], id: \.self) { Text("\($0) px") }
                    }
                    TextField("常用水印文字", text: $stamp)
                    LabeledContent("图库原片", value: ByteCountFormatter.string(fromByteCount: library.shots.reduce(0) { $0 + $1.bytes } + library.movies.reduce(0) { $0 + $1.bytes }, countStyle: .file))
                    if let date = Self.expiry {
                        DisclosureGroup("签名有效至 " + date.formatted(.dateTime.year().month().day().hour().minute())) {
                            Text("到期后，解锁 iPhone 并与已配对的 Mac 接入同一无线网络，在 Mac 上双击「安装或续签」。找不到手机时再用数据线。请保留本应用，避免丢失图库。")
                        }
                    }
                }
                Section("快速上手") {
                    DisclosureGroup("第一次传图") {
                        Text("户外用相机直连 AP，扫描机身网络名和密码后点「连接并记住」。在家可用路由器 STA，让相机和手机连接同一 Wi-Fi。连上后轻点「相机相册」选片，选择传入图库。拍摄和传图期间请保持应用在前台。")
                    }
                    DisclosureGroup("如何处理 NEF？") {
                        Text("优先在机身选用无损压缩。通过相机相册或「文件」选择 NEF。系统照片可能只提供配对的 JPEG，请核对 RAW 标签。原文件不会被改写，成片可另存到系统照片。")
                        Text("想保留拍摄时的配方效果，点「RAW → 机内色彩」使用内嵌预览，分辨率取决于文件。需要调白平衡、恢复高光或导出 16 位 TIFF 时，选「RAW 显影」。")
                    }
                    DisclosureGroup("Wi-Fi 连不上") {
                        Text("Z50II 的 C 固件 1.10 起，可在 AP mode 开启「Wi-Fi 始终开启」。待机时机身会停发信号，请半按快门唤醒。批量传图前可延长 c3 的待机定时器。若仍连不上，请关闭其他相机应用，再核对本地网络权限、密码和 IP 地址。")
                    }
                    DisclosureGroup("怎样批量调色？") {
                        Text("编辑一张照片后，从更多菜单复制配方。在图库长按照片开始多选，点「调色」选择粘贴。默认保留每张照片自己的裁剪和边框。")
                    }
                    DisclosureGroup("怎样挑滤镜和调整优化强度？") {
                        Text("人像可以先试奶油，晴天试通透，夜景试灯火。长按喜欢的滤镜可收藏到「常用」。点「一键优化」后，拖动强度看效果，按住画面对比原图，再点「已优化」可以关闭。")
                        Text("应用在手机上分析明暗分布、色彩和人脸区域。逆光时适当给面部补光，夜景时保留暗部氛围。")
                    }
                    DisclosureGroup("怎样只留画面的一部分？") {
                        Text("点「裁切 → 自由」，拖边或角改变范围，拖框内移动位置。想固定画幅可选 3:4 或 9:16 等比例。点「完成裁切」看结果，点撤销可以退回上一步。")
                    }
                    DisclosureGroup("怎样添加尼康参数水印？") {
                        Text("在编辑器点「水印」里的 Nikon 参数水印。选择 4:3 可以给竖幅照片加横向虚化背景。点「调整」修改参数或背景，点亮的水印按钮可以再次点击关闭。在图库多选后点「水印」，每张照片会使用各自的机型和拍摄参数。")
                    }
                    Link("查看尼康 Z50II 官方连接说明", destination: URL(string: "https://onlinemanual.nikonimglib.com/z50II/zh-cn/24-02.html")!)
                }
                Section("隐私与存储") {
                    Text("照片保存在应用沙盒。卸载会移除图库，请保留存储卡原件。只有主动分享或上传才会把文件交给所选服务；原文件可能包含位置等元数据。")
                    Text("\(Brand.name)  \(Brand.version)  ·  个人版\n独立应用，机身插图与演示样片为生成素材。").smallCaption()
                }
            }
            .navigationTitle("设置与帮助").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }
    }
}
