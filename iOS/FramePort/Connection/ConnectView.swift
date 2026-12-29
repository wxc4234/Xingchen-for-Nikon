import SwiftUI
import NetworkExtension

struct ConnectView: View {
    @EnvironmentObject private var camera: CameraStore
    @EnvironmentObject private var ble: BluetoothLink
    @Environment(\.dismiss) private var dismiss
    @State private var bluetooth: Bool
    @State private var advanced = false
    @State private var confirm = false
    @State private var reconnect = false
    @Environment(\.scenePhase) private var phase
    #if HOTSPOT
    @AppStorage("cameraSSID") private var ssid = ""
    @State private var password = ""
    @State private var hotspotError: String?
    #endif

    init(useBluetooth: Bool) { _bluetooth = State(initialValue: useBluetooth) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Picker("连接方式", selection: $bluetooth) {
                        Text("Wi-Fi 传图与遥控").tag(false)
                        Text("蓝牙发现").tag(true)
                    }.pickerStyle(.segmented)
                    if bluetooth { discovery } else { wifi }
                }.padding(20)
            }.background(Color.ink)
            .navigationTitle("连接相机").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }
        .onDisappear { ble.stopSearch() }
        .onChange(of: camera.online) { _, value in if value { dismiss() } }
        .onChange(of: phase) { _, state in
            if state == .active && reconnect && !camera.online {
                reconnect = false
                camera.connect()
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
            Button("断开连接", role: .destructive) { confirm = true }.buttonStyle(.bordered)
        } else {
            Text("连接 Nikon Z50II").font(.title2.bold())
            VStack(alignment: .leading, spacing: 19) {
                step("1", "开启相机热点", "网络菜单 → 连接至智能设备 → Wi-Fi 连接（AP mode）→ 建立 Wi-Fi 连接。")
                step("2", "让 iPhone 加入相机 Wi-Fi", "在「设置 → 无线局域网」里选择机身显示的网络，输入相机屏幕上的密码。提示无互联网时仍保持连接。")
                step("3", "回到\(Brand.name)，轻点连接", "首次连接请允许访问本地网络。已加过相机热点时，可以直接尝试连接。")
            }.padding(18).panel()
            #if HOTSPOT
            DisclosureGroup("在应用内加入相机热点") {
                TextField("相机网络名称", text: $ssid).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Wi-Fi 密码", text: $password)
                Button("加入热点并连接") { join() }.disabled(ssid.isEmpty || password.isEmpty)
                if let hotspotError { Text(hotspotError).smallCaption() }
            }
            #endif
            if let message = camera.message {
                Label(message, systemImage: camera.reconnecting ? "arrow.triangle.2.circlepath" : "exclamationmark.triangle").font(.footnote).foregroundStyle(Color.orange)
                if !camera.reconnecting { Button("检查\(Brand.name)权限") { openSettings() } }
            }
            Button {
                if camera.connecting { camera.disconnect() } else { camera.connect() }
            } label: {
                HStack {
                    if camera.connecting { ProgressView().tint(.black) }
                    Text(camera.connecting ? "正在连接 · 取消" : camera.message == nil ? "已加入 Wi-Fi，连接相机" : "重新连接")
                }
            }.buttonStyle(GoldButton())
            Toggle("从设置返回时自动尝试连接", isOn: $reconnect).font(.subheadline).tint(.gold)
            DisclosureGroup("同一局域网或自定义地址", isExpanded: $advanced) {
                VStack(alignment: .leading) {
                    Text("在 STA 模式下请填机身的 IPv4 地址。相机需要允许 PTP/IP 会话。").smallCaption()
                    HStack {
                        TextField("相机 IP", text: $camera.host).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                        Button("恢复默认") { camera.host = "192.168.1.1" }
                    }
                }.padding(.top, 8)
            }.font(.subheadline).disabled(camera.connecting)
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
            }.disabled(camera.connecting).accessibilityIdentifier("demo-camera")
        }
    }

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
            Button("继续连接 Wi-Fi") { bluetooth = false }.buttonStyle(GoldButton())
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

    #if HOTSPOT
    private func join() {
        let config = NEHotspotConfiguration(ssid: ssid, passphrase: password, isWEP: false)
        password = ""
        config.joinOnce = false
        NEHotspotConfigurationManager.shared.apply(config) { error in
            DispatchQueue.main.async {
                if let error, (error as NSError).code != NEHotspotConfigurationError.alreadyAssociated.rawValue {
                    hotspotError = error.localizedDescription
                } else {
                    hotspotError = nil
                    camera.connect()
                }
            }
        }
    }
    #endif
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
                Section("常用设置") {
                    Picker("边拍边传", selection: $camera.autoFormat) {
                        ForEach(TransferFormat.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    Picker("默认导出长边", selection: $limit) {
                        Text("原尺寸").tag(0)
                        ForEach([4096, 2048, 1080], id: \.self) { Text("\($0) px") }
                    }
                    TextField("常用水印文字", text: $stamp)
                    LabeledContent("图库原片", value: ByteCountFormatter.string(fromByteCount: library.shots.reduce(0) { $0 + $1.bytes }, countStyle: .file))
                    if let date = Self.expiry {
                        DisclosureGroup("签名有效至 " + date.formatted(.dateTime.year().month().day().hour().minute())) {
                            Text("到期后，解锁 iPhone 并与已配对的 Mac 接入同一无线网络，在 Mac 上双击「安装或续签」。找不到手机时再用数据线。请保留本应用，避免丢失图库。")
                        }
                    }
                }
                Section("快速上手") {
                    DisclosureGroup("第一次传图") {
                        Text("在相机上建立 Wi-Fi 连接，用 iPhone 加入该热点。回到\(Brand.name)连接相机，轻点「相机相册」选片，选择传入图库。拍摄和传图期间请保持应用在前台。")
                    }
                    DisclosureGroup("如何处理 NEF？") {
                        Text("优先在机身选用无损压缩。通过相机相册或「文件」选择 NEF。系统照片可能只提供配对的 JPEG，请核对 RAW 标签。原文件不会被改写，成片可另存到系统照片。")
                        Text("想保留拍摄时的配方效果，点「RAW → 机内色彩」使用内嵌预览，分辨率取决于文件。需要调白平衡、恢复高光或导出 16 位 TIFF 时，选「RAW 显影」。")
                    }
                    DisclosureGroup("Wi-Fi 连不上") {
                        Text("关闭正在连接相机的其他应用，确认本地网络权限、相机热点和 IP 地址。若固件拒绝会话，可改用读卡器从「文件」导入。蓝牙连接不会自动开启相机 Wi-Fi。")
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
