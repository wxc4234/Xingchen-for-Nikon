import SwiftUI
import CryptoKit

@MainActor
final class CameraStore: ObservableObject {
    @Published private(set) var info: CameraInfo?
    @Published private(set) var simulated = false
    @Published private(set) var connecting = false
    @Published private(set) var message: String?
    @Published private(set) var files = [CameraFile]()
    @Published private(set) var loading = false
    @Published private(set) var jobs = [Job]()
    @Published private(set) var auto = false
    @Published private(set) var settings = [CameraSetting]()
    @Published private(set) var parametersBusy = false
    @Published private(set) var frame: UIImage?
    @Published private(set) var live = false
    @Published private(set) var focusArea: LiveArea?
    @Published private(set) var focusPoint: CGPoint?
    @Published private(set) var recentCapture: CaptureReview?
    private var focusTask: Task<Void,Never>?
    private var shooting = false
    private var previewShot: Task<Void,Never>?
    @Published var remoteError: String?
    @Published var galleryError: String?
    @Published var queueVisible = false
    @Published var host = "192.168.1.1"
    @Published private(set) var savedRouter: String?
    @Published private(set) var preferRouter = false
    @Published private(set) var usingRouter = false
    private let preferences: UserDefaults
    @Published var connectOnLaunch = false {
        didSet { preferences.set(connectOnLaunch, forKey: "connectOnLaunch") }
    }
    @Published private var autoImportBody: Data?
    private var smart = false
    private var launchChecked = false
    private var fallbackToHotspot = false
    private var identityKey: String { usingRouter ? "lastRouterBody" : "lastHotspotBody" }

    // 本机仅保存用于比对的标记。没有可靠身份时不跨网络自动切换或开启边拍边传。
    private func marker(_ device: CameraInfo) -> Data? {
        guard !simulated, !device.identity.isEmpty else { return nil }
        return Data(SHA256.hash(data: Data((device.model + "|" + device.identity).utf8)))
    }

    var canRememberAutoImport: Bool { info.flatMap(marker) != nil }
    var rememberAutoImport: Bool {
        guard let body = info.flatMap(marker) else { return false }
        return autoImportBody == body
    }

    func rememberAutoImport(_ enabled: Bool) {
        guard let body = info.flatMap(marker) else { return }
        autoImportBody = enabled ? body : nil
        preferences.set(autoImportBody, forKey: "autoImportBody")
        setAuto(enabled)
    }

    func connectAtLaunch() {
        guard !launchChecked else { return }
        launchChecked = true
        if connectOnLaunch && hasQuickConnect && foreground { quickConnect() }
    }
    @Published var autoFormat: TransferFormat {
        didSet { preferences.set(autoFormat.rawValue, forKey: "autoFormat") }
    }
    // 体验视频接收不能覆盖下次连接真实机身时使用的照片格式。
    @Published private var demoFormat = TransferFormat.all
    var receiverFormat: TransferFormat {
        get { simulated ? demoFormat : autoFormat }
        set {
            if simulated { demoFormat = newValue }
            else { autoFormat = newValue }
        }
    }
    @Published private var remaining: [UInt32] = []
    let library: Library
    private var session: CameraSession?
    private var linkTask: Task<Void, Never>?
    private var listTask: Task<Void, Never>?
    private var monitor: Task<Void, Never>?
    private var transfer: Task<Void, Never>?
    private var preview: Task<Void, Never>?
    private var known: Set<UInt32> = []
    private var pendingSizes = [UInt32: Int]()
    @Published private var activeKey: String?
    private var generation = UUID()
    private var listID = UUID()
    private var inspecting: UUID?
    private var liveID = UUID()
    private let createSession: (String) -> CameraSession
    private let queueURL: URL?
    @Published private(set) var waitingForWiFi = false
    @Published private var savedNetwork: CameraNetwork?
    private let wifi: (any CameraWiFiLink)?
    private let vault: CameraNetworkVault
    private var target: CameraNetwork?
    private var rememberNetwork = true
    private var handshake = UUID()
    private var verifiedSSID = false
    private var pathCheck: Task<Void, Never>?
    private var recovery: Recovery?
    private var recentRetries = [ContinuousClock.Instant]()
    private var health: Task<Void, Never>?
    private var foreground = true
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var transferStarted = ContinuousClock.now
    private var lastUIUpdate = ContinuousClock.now
    private var initialOffset: Int?
    private var pendingEvents = Set<UInt32>()
    private var hasBaseline = false
    private let thumbs = NSCache<NSString, NSData>()
    @Published private(set) var transferRate: String?
    @Published private(set) var connectionTime: String?
    @Published private(set) var previewTime: String?
    @Published private(set) var lastTransferRate: String?
    private var linkStarted = ContinuousClock.now
    private var connectedAt = ContinuousClock.now

    private func elapsed(since start: ContinuousClock.Instant) -> String {
        let interval = (ContinuousClock.now - start).components
        let seconds = Double(interval.seconds) + Double(interval.attoseconds) * 1e-18
        return seconds < 0.1 ? "少于 0.1 秒" : String(format: "%.1f 秒", seconds)
    }

    private struct Recovery {
        let device: CameraInfo
        let address: String
        var resume: Set<String>
        let watch: Bool
        let previous: Set<UInt32>?
    }

    var reconnecting: Bool { connecting && recovery != nil }

    var online: Bool { info != nil }
    var pending: Int { jobs.filter { !$0.state.finished }.count }
    var more: Bool { !remaining.isEmpty }
    var downloading: Bool { activeKey != nil }
    var battery: String? { settings.first { $0.id == 0x5001 }.map { $0.format($0.current) } }

    init(library: Library, queueURL: URL? = nil, wifi: (any CameraWiFiLink)? = nil,
         vault: CameraNetworkVault = CameraNetworkVault(), preferences: UserDefaults = .standard,
         createSession: @escaping (String) -> CameraSession = CameraSession.init(host:)) {
        self.library = library
        self.queueURL = queueURL
        self.createSession = createSession
        self.wifi = wifi
        self.vault = vault
        self.preferences = preferences
        autoFormat = TransferFormat(rawValue: preferences.string(forKey: "autoFormat") ?? "") ?? .raw
        connectOnLaunch = preferences.bool(forKey: "connectOnLaunch")
        autoImportBody = preferences.data(forKey: "autoImportBody")
        if let address = preferences.string(forKey: "cameraHotspotIP"), CameraAddress.valid(address) { host = address }
        if let address = preferences.string(forKey: "cameraRouterIP"), CameraAddress.valid(address) {
            savedRouter = address
            preferRouter = preferences.bool(forKey: "cameraPreferRouter")
        }
        #if HOTSPOT
        if wifi != nil { savedNetwork = vault.load() }
        #endif
        wifi?.pathChanged = { [weak self] in self?.networkChanged() }
        thumbs.totalCostLimit = 12 * 1024 * 1024
        thumbs.countLimit = 120
        // 被系统结束后保留选片，重新打开只恢复为暂停，不擅自联网。
        if let queueURL, let data = try? Data(contentsOf: queueURL),
           let entries = try? JSONDecoder().decode([CameraFile].self, from: data) {
            for entry in entries where entry.size > 0 {
                let bytes = entry.confirmedBytes
                jobs.append(Job(file: entry, bytes: min(bytes, Int(entry.size)), state: .paused))
            }
        }
    }

    private func saveQueue() {
        guard let queueURL else { return }
        let entries = jobs.compactMap { job -> CameraFile? in
            guard !job.state.finished, !job.id.contains("DEMO|") else { return nil }
            var entry = job.file
            entry.thumb = nil
            return entry
        }
        do {
            try JSONEncoder().encode(entries).write(to: queueURL, options: [.atomic, .completeFileProtection])
        } catch { library.toast("未能保存传输列表，请检查储存空间") }
    }

    var savedSSID: String? { savedNetwork?.ssid }
    var hotspotAddress: String { savedNetwork?.address ?? preferences.string(forKey: "cameraHotspotIP") ?? "192.168.1.1" }
    var suggestedRouter: String {
        if let savedRouter { return savedRouter }
        if let old = preferences.string(forKey: "cameraHost"), old != "192.168.1.1", CameraAddress.valid(old) { return old }
        return ""
    }
    var quickRouter: Bool { savedRouter != nil && (preferRouter || savedNetwork == nil) }
    var hasQuickConnect: Bool { savedRouter != nil || savedNetwork != nil }

    func quickConnect() {
        guard !connecting && !online else { return }
        if canRestoreLink { retryAfterWake() }
        else if quickRouter, let savedRouter { connect(router: savedRouter, smart: true) }
        else if let savedNetwork { connect(network: savedNetwork, smart: true) }
    }

    func forgetRouter() {
        guard !online, !connecting else { return }
        savedRouter = nil
        preferRouter = false
        if usingRouter { recovery = nil; usingRouter = false }
        preferences.removeObject(forKey: "lastRouterBody")
        preferences.removeObject(forKey: "cameraRouterIP")
        preferences.removeObject(forKey: "cameraHost")
        preferences.removeObject(forKey: "cameraPreferRouter")
        message = nil
    }
    var canRestoreLink: Bool { !connecting && recovery != nil }

    func connectSaved() {
        guard let savedNetwork else { return }
        connect(network: savedNetwork)
    }

    func forgetNetwork() {
        guard !online, !connecting, let savedNetwork else { return }
        guard vault.clear() else { message = "未能清除钥匙串，请解锁手机后再试。"; return }
        wifi?.forget(savedNetwork.ssid)
        preferences.removeObject(forKey: "cameraSSID")
        self.savedNetwork = nil
        preferences.removeObject(forKey: "lastHotspotBody")
        recovery = nil
        target = nil
        message = nil
    }

    func connect(demo: Bool = false, network: CameraNetwork? = nil, remember: Bool = true, router: String? = nil, smart: Bool = false) {
        guard session == nil, !connecting else { return }
        let address = (router ?? network?.address ?? host).trimmingCharacters(in: .whitespacesAndNewlines)
        guard demo || CameraAddress.valid(address) else { message = "请输入相机的局域网 IPv4 地址。"; return }
        if let issue = network?.validation { message = issue; return }
        host = address
        usingRouter = !demo && router != nil
        recovery = nil
        recentRetries = []
        target = (demo || usingRouter) ? nil : network
        rememberNetwork = remember
        self.smart = smart
        fallbackToHotspot = false
        startLink(demo: demo)
    }

    // 用户唤醒相机后可以立即重试。保留原机身份和未暂停的传输列表。
    func retryAfterWake() {
        guard !online, waitingForWiFi || canRestoreLink else { return }
        recentRetries = []
        startLink(demo: false)
    }

    private func startLink(demo: Bool) {
        generation = UUID()
        linkTask?.cancel()
        session?.abort()
        session = nil
        connecting = true
        waitingForWiFi = false
        simulated = demo
        if demo { demoFormat = .all }
        updateIdleTimer()
        guard demo || foreground else { message = "回到前台后会自动重连"; return }
        if !fallbackToHotspot { linkStarted = .now }
        let current = generation
        let deadline = ContinuousClock.now.advanced(by: .seconds(120))
        message = demo ? nil : recovery == nil ? "正在连接相机" : "连接中断，正在恢复"
        linkTask = Task { [self] in
            if smart && recovery == nil && !fallbackToHotspot && sameSavedBody,
               let savedNetwork, let savedRouter, let wifi {
                message = "正在判断相机热点和路由器连接"
                let state = await wifi.state(for: savedNetwork)
                guard generation == current, !Task.isCancelled else { return }
                let reachable = wifi.onLocalSubnet(savedRouter)
                usingRouter = state != .ready && state != .offline && (reachable ?? preferRouter)
                target = usingRouter ? nil : savedNetwork
                host = usingRouter ? savedRouter : savedNetwork.address
                message = usingRouter ? "先在当前 Wi-Fi 连接相机" : "正在连接相机热点"
            }
            let address = recovery?.address ?? host
            let approved = rememberNetwork && target != nil && target == savedNetwork
            let retries: [Duration] = approved ? [.seconds(12), .seconds(28), .seconds(45)] : []
            let gate = demo ? nil : wifi.map { CameraNetworkGate($0, retryDelays: retries) }
            let delays: [Int]
            if recovery != nil {
                // STA 下手机仍连着路由器，Wi-Fi 可用并不代表休眠的机身已经回来。
                delays = usingRouter ? [600, 1600, 3500, 7000, 10000, 15000, 20000, 25000, 30000] : [600, 1600, 3500, 7000]
            } else { delays = target != nil ? [0, 900, 2000] : [0] }
            for (index, delay) in delays.enumerated() {
                do {
                    if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
                    try await gate?.wait(for: target, remember: rememberNetwork, until: deadline) { [weak self] text, waiting in
                        guard let self, generation == current else { return }
                        if message != text { message = text }
                        if waitingForWiFi != waiting { waitingForWiFi = waiting }
                    }
                    try Task.checkCancellation()
                    guard generation == current else { return }
                    waitingForWiFi = false
                    if !demo { message = index == 0 ? "正在确认相机，请允许访问本地网络" : "正在重新连接机身 \(index + 1)/\(delays.count)" }
                    let camera = demo ? CameraSession(command: DemoWire(), event: DemoWire()) : createSession(address)
                    session = camera
                    let attempt = UUID()
                    handshake = attempt
                    let device = try await identify(camera, attempt: attempt, current: current)
                    guard generation == current, !Task.isCancelled else { camera.abort(); return }
                    guard session === camera else { throw CameraFault.lost }
                    if let plan = recovery, device.model != plan.device.model || device.identity != plan.device.identity {
                        disconnect(abrupt: true)
                        message = "这不是刚才的相机，已保留暂停的任务。请确认 Wi-Fi 后重新连接。"
                        return
                    }
                    if smart, recovery == nil, let expected = preferences.data(forKey: identityKey), marker(device) != expected {
                        disconnect(abrupt: true)
                        message = "这个地址上的相机已更换。请确认机身后从连接设置重新添加。"
                        return
                    }
                    if let target, let wifi {
                        let route = await wifi.state(for: target)
                        try Task.checkCancellation()
                        guard session === camera, route != .other, route != .offline else { throw CameraFault.lost }
                    }
                    verifiedSSID = gate?.verified == true
                    await connected(device, camera: camera, address: address, id: current)
                    return
                } catch {
                    guard generation == current, !Task.isCancelled else { return }
                    handshake = UUID()
                    session?.abort()
                    session = nil
                    let fault = error as? CameraFault
                    if smart, usingRouter, recovery == nil, sameSavedBody, !fallbackToHotspot, let savedNetwork,
                       fault == .lost || fault == .timeout {
                        // STA 目标未响应，仅当此前两种方式均确认过同一机身才转用 AP。
                        fallbackToHotspot = true
                        usingRouter = false
                        target = savedNetwork
                        host = savedNetwork.address
                        startLink(demo: false)
                        message = "路由器上的相机未响应，改用已记住的相机热点"
                        return
                    }
                    if index + 1 < delays.count, let fault,
                       [.timeout, .lost, .refused, .response(0x2019)].contains(fault) {
                        if usingRouter {
                            message = "正在等待路由器上的相机，请半按快门唤醒"
                            waitingForWiFi = true
                        } else if let wifi, let target, await wifi.state(for: target) != .ready {
                            guard generation == current, !Task.isCancelled else { return }
                            // 若 Wi-Fi 在握手中消失，先等它恢复，禁止在其他路由上反复发起会话。
                            message = "相机热点已中断，正在等待恢复"
                        } else {
                            guard generation == current, !Task.isCancelled else { return }
                            message = "机身暂未响应，正在重试"
                        }
                        continue
                    }
                    connecting = false
                    waitingForWiFi = false
                    simulated = false
                    let suggest = usingRouter && (fault == .lost || fault == .timeout || error as? CameraWiFiIssue == .timeout)
                    let reason = suggest ? "未找到路由器上的相机。确认手机和相机连着同一 Wi-Fi，再核对机身 IP 和本地网络权限。" : error.localizedDescription
                    message = reason + (recovery == nil ? "" : " 已保留传输进度。")
                    updateIdleTimer()
                    return
                }
            }
        }
    }

    private var sameSavedBody: Bool {
        guard let router = preferences.data(forKey: "lastRouterBody"),
              let direct = preferences.data(forKey: "lastHotspotBody") else { return false }
        return router == direct
    }

    private func identify(_ camera: CameraSession, attempt: UUID, current: UUID) async throws -> CameraInfo {
        let guid = UserDefaults.standard.string(forKey: "ptpGuid").flatMap(UUID.init(uuidString:)) ?? UUID()
        UserDefaults.standard.set(guid.uuidString, forKey: "ptpGuid")
        return try await camera.begin(guid: guid, objectAdded: { [weak self] id in
            await self?.noticed(id, on: current)
        }, disconnected: { [weak self] in
            await self?.eventDisconnected(attempt, current: current)
        })
    }

    private func eventDisconnected(_ attempt: UUID, current: UUID) {
        guard generation == current, handshake == attempt else { return }
        if online { lost(current) }
        else { session?.abort(); session = nil }
    }

    private func connected(_ device: CameraInfo, camera: CameraSession, address: String, id: UUID) async {
        let plan = recovery
        connectedAt = .now
        connectionTime = simulated ? nil : elapsed(since: linkStarted)
        previewTime = nil
        info = device
        connecting = false
        waitingForWiFi = false
        message = nil
        recovery = nil
        updateIdleTimer()
        var failedToSave = false
        if !simulated {
            if usingRouter {
                preferences.set(marker(device), forKey: identityKey)
                savedRouter = address
                preferences.set(address, forKey: "cameraRouterIP")
            } else {
                preferences.set(address, forKey: "cameraHotspotIP")
            }
            preferRouter = usingRouter
            preferences.set(usingRouter, forKey: "cameraPreferRouter")
            if rememberNetwork, let target {
                if savedNetwork == target || vault.save(target) {
                    preferences.set(marker(device), forKey: identityKey)
                    savedNetwork = target
                    UserDefaults.standard.removeObject(forKey: "cameraSSID")
                } else { failedToSave = true }
            }
        }
        if let plan {
            for i in jobs.indices where plan.resume.contains(jobs[i].id) && jobs[i].state == .paused {
                jobs[i].state = .queued
            }
            library.toast(plan.resume.isEmpty ? "已重新连接" : "已重新连接，继续传图")
            startNext()
            if plan.watch { watch(previous: plan.previous) }
        } else {
            if rememberAutoImport { watch(previous: nil) }
            library.toast(failedToSave ? "已连接，但未能记住相机网络" : auto ? "已连接，自动接收\(receiverFormat == .movies ? "新视频" : "新照片")" : "已连接 \(device.model)")
        }
        refresh()
        if !simulated {
            maintainLink(id, camera: camera)
            // 只有一条命令通道。让第一行相片优先占用，避免十几次参数往返拖慢首屏。
            while loading && files.count < 3 && ContinuousClock.now - connectedAt < .seconds(2) {
                do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
                guard generation == id else { return }
            }
        }
        guard generation == id else { return }
        await readSettings()
    }

    private func noticed(_ object: UInt32, on id: UUID) {
        guard generation == id, auto, object != 0, object != .max, pendingEvents.count < 100 else { return }
        pendingEvents.insert(object)
    }

    private func lost(_ id: UUID) {
        guard id == generation, let info else { return }
        let network = target
        let wasRouter = usingRouter
        let running = jobs.filter { $0.state == .downloading || $0.state == .queued }
        let plan = Recovery(device: info, address: host, resume: Set(running.map(\.id)),
                            watch: auto, previous: hasBaseline ? known : nil)
        let safe = !simulated && !info.identity.isEmpty
        disconnect(abrupt: true)
        guard safe else { message = CameraFault.lost.localizedDescription; return }
        target = network
        usingRouter = wasRouter
        recovery = plan
        // 限制连续“握手成功后立刻掉线”的循环。网络尚未就绪时不消耗机身重试。
        recentRetries.removeAll { ContinuousClock.now - $0 > .seconds(100) }
        if recentRetries.count >= 4 {
            message = "相机频繁断开，已保留进度。请唤醒相机后重试。"
            return
        }
        recentRetries.append(.now)
        startLink(demo: false)
    }

    private func networkChanged() {
        guard let wifi, foreground, online, !simulated else { return }
        pathCheck?.cancel()
        let id = generation
        pathCheck = Task { [weak self] in
            // 切换路由时系统会短暂上报无路径，先等它稳定，避免打断仍在前进的下载。
            do { try await Task.sleep(for: .milliseconds(850)) } catch { return }
            guard let self, generation == id, foreground else { return }
            let state = await wifi.state(for: target)
            guard generation == id, !Task.isCancelled, foreground else { return }
            if state == .offline || state == .other { lost(id); return }
            // 普通家庭网络的名称对星辰不可见。从可确认的热点跳到未知网络时再查一次。
            if state == .unknown && verifiedSSID {
                let last = lastUIUpdate
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                let check = await wifi.state(for: target)
                guard generation == id, !Task.isCancelled, foreground, last == lastUIUpdate else { return }
                if check != .ready { lost(id) }
            }
        }
    }

    private func maintainLink(_ id: UUID, camera: CameraSession) {
        health?.cancel()
        health = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                guard let self, self.generation == id else { return }
                if !self.foreground || self.downloading || self.live || self.loading || self.parametersBusy || self.auto { continue }
                await self.probe(camera, id: id)
            }
        }
    }

    private func probe(_ camera: CameraSession, id: UUID) async {
        do { try await camera.checkLink() }
        catch CameraFault.lost { lost(id) }
        catch CameraFault.timeout { lost(id) }
        catch { /* 忙碌或暂时无法访问存储卡不等于链路中断。 */ }
    }

    func applicationActive(_ active: Bool) {
        guard foreground != active else { return }
        foreground = active
        updateIdleTimer()
        if active {
            finishBackground()
            if connecting && session == nil { startLink(demo: false); return }
            networkChanged()
            if let session, online {
                startNext()
                if !downloading && !simulated {
                    let id = generation
                    Task { await probe(session, id: id) }
                }
            }
        } else {
            stopLive()
            if connecting && !simulated {
                generation = UUID()
                linkTask?.cancel()
                session?.abort()
                session = nil
                message = "回到前台后会自动继续"
            }
            guard downloading, backgroundTask == .invalid else { return }
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "保存当前相机原片") { [weak self] in
                guard let self else { return }
                self.finishBackground()
                if !self.foreground && self.downloading { self.lost(self.generation) }
            }
            if backgroundTask == .invalid { lost(generation) }
        }
    }

    private func finishBackground() {
        guard backgroundTask != .invalid else { return }
        let token = backgroundTask
        backgroundTask = .invalid
        UIApplication.shared.endBackgroundTask(token)
    }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = foreground && (downloading || (connecting && !simulated) || auto || live || shooting)
    }

    func disconnect(abrupt: Bool = false) {
        generation = UUID()
        recovery = nil
        smart = false
        fallbackToHotspot = false
        pathCheck?.cancel()
        target = nil
        usingRouter = false
        verifiedSSID = false
        waitingForWiFi = false
        linkTask?.cancel()
        health?.cancel()
        listTask?.cancel()
        inspecting = nil
        setAuto(false)
        pauseAll()
        finishBackground()
        let wasLive = live
        preview?.cancel()
        if let session {
            if abrupt || connecting { session.abort() }
            else {
                Task {
                    if wasLive { _ = try? await session.call(0x9202) }
                    await session.end()
                }
            }
        }
        session = nil
        connecting = false
        info = nil
        connectionTime = nil
        previewTime = nil
        lastTransferRate = nil
        simulated = false
        message = nil
        files = []
        settings = []
        remaining = []
        live = false
        liveID = UUID()
        resetCapture()
        focusArea = nil
        focusPoint = nil
        focusTask?.cancel()
        frame = nil
        loading = false
        parametersBusy = false
        galleryError = nil
        remoteError = nil
        updateIdleTimer()
    }

    // 选中的原片优先，缩略图、参数刷新和轮询不用抢同一个 PTP 命令通道。
    private func waitForSlot(_ camera: CameraSession) async throws {
        while downloading || !foreground || inspecting != nil {
            try await Task.sleep(for: .milliseconds(150))
        }
        try Task.checkCancellation()
        guard session === camera else { throw CancellationError() }
    }

    private func thumbnail(for photo: CameraFile, camera: CameraSession) async throws -> Data? {
        guard let info, !info.operations.isDisjoint(with: [0x100A, 0x90C4]) else { return nil }
        let key = photo.key as NSString
        let cacheable = !photo.dateString.isEmpty && !info.identity.isEmpty && !simulated
        if cacheable, let hit = thumbs.object(forKey: key) { return hit as Data }
        try await waitForSlot(camera)
        guard let bytes = try? await camera.thumbnail(photo.id) else { return nil }
        if cacheable { thumbs.setObject(bytes as NSData, forKey: key, cost: bytes.count) }
        return bytes
    }

    // 一次只优化屏幕中可见的照片。快速滑动时取消后面的请求，不让旧缩略图堵住大图和原片。
    func sharpenGrid(_ file: CameraFile) async throws -> Data? {
        guard !file.movie, let session, online else { return nil }
        try await waitForSlot(session)
        let bytes = try await session.gridPhoto(file)
        try Task.checkCancellation()
        guard self.session === session else { throw CancellationError() }
        return bytes
    }

    func inspect(_ file: CameraFile, fine: Bool) async throws -> CardDetail {
        guard let session, online else { throw CameraFault.lost }
        let token = UUID()
        inspecting = token
        defer { if inspecting == token { inspecting = nil } }
        if file.movie {
            let poster: Data?
            if let thumb = file.thumb { poster = thumb }
            else { poster = try? await session.thumbnail(file.id) }
            guard let poster, let image = UIImage(data:poster) else { throw Note("相机没有提供视频封面，传入原件后可在图库的视频页回放。") }
            return CardDetail(image:image,kind:.grid,finer:false)
        }
        if alreadySaved(file), let saved = library.shots.first(where: { $0.importedFrom == file.key }),
           let image = try? await RenderEngine.shared.render(saved, Recipe(), limit: fine ? 6000 : 2560) {
            try Task.checkCancellation()
            guard self.session === session else { throw CancellationError() }
            return CardDetail(image: image, kind: .local, finer: !fine && max(saved.width, saved.height) > 2560)
        }
        try Task.checkCancellation()
        guard self.session === session, foreground else { throw CancellationError() }
        let result = try await session.picture(file, fine: fine)
        try Task.checkCancellation()
        guard self.session === session else { throw CancellationError() }
        return result
    }

    func loadNearEnd(format: TransferFormat = .all, query: String = "", excluding: Set<String> = []) {
        guard online, more, !loading, galleryError == nil else { return }
        refresh(next: true) { item in
            format.includes(item) && !excluding.contains(item.key) &&
                (query.isEmpty || item.name.localizedCaseInsensitiveContains(query) || item.dateString.contains(query))
        }
    }

    func refresh(next: Bool = false, thumbnailNeeded: @escaping (CameraFile) -> Bool = { _ in true }) {
        guard let session, online, !loading else { return }
        loading = true
        galleryError = nil
        let token = UUID()
        listID = token
        listTask = Task {
            defer { if listID == token { loading = false } }
            do {
                if !next {
                    try await waitForSlot(session)
                    let handles = try await session.handles()
                    try Task.checkCancellation()
                    remaining = handles.reversed()
                    files = []
                }
                var count = 0
                while !remaining.isEmpty && count < 36 {
                    try await waitForSlot(session)
                    guard let id = remaining.popLast() else { break }
                    do {
                        guard var photo = try await session.file(id) else { continue }
                        if thumbnailNeeded(photo) { photo.thumb = try await thumbnail(for: photo, camera: session) }
                        try Task.checkCancellation()
                        if previewTime == nil, !simulated, photo.thumb?.isEmpty == false {
                            previewTime = elapsed(since: connectedAt)
                        }
                        if let index = files.firstIndex(where: { $0.id == id }) { files[index] = photo }
                        else { files.append(photo) }
                        // 长时间翻卡时只保留最近几屏的小图，之前的照片可由会话缓存或机身重新填充。
                        if files.count > 108 { files[files.count - 109].thumb = nil }
                        count += 1
                    } catch CameraFault.response(0x2009) { continue }
                }
            } catch {
                if !Task.isCancelled { galleryError = error.localizedDescription }
            }
        }
    }

    private func acceptNew(_ handles: Set<UInt32>, camera: CameraSession) async throws {
        let new = handles.subtracting(known).sorted()
        guard new.count <= 100 else { throw Note("存储卡内容变化较多，请刷新后重新开启边拍边传。") }
        for id in new {
            try await waitForSlot(camera)
            do {
                let entry = try await camera.file(id, includePending: true)
                try Task.checkCancellation()
                if var item = entry {
                    // 写卡尚未结束时，ObjectAdded 可能先于有效长度到达。
                    // 等下次轮询再读文件信息，不入队空文件，也不阻塞其余照片。
                    if item.waitingForSize {
                        pendingSizes[id, default: 0] += 1
                        if pendingSizes[id, default: 0] < 12 { continue }
                        pendingSizes[id] = nil
                        known.insert(id)
                        if receiverFormat.receives(item, demo: simulated) {
                            library.toast("\(item.name) 尚无有效长度，请写卡完成后在相机相册重试")
                        }
                        continue
                    }
                    files.removeAll { $0.id == id }
                    files.insert(item, at: 0)
                    if receiverFormat.receives(item,demo:simulated) { enqueue([item],show:false) }
                    known.insert(id)
                    item.thumb = try await thumbnail(for: item, camera: camera)
                    try Task.checkCancellation()
                    if let i = files.firstIndex(where: { $0.key == item.key }) { files[i] = item }
                }
                pendingSizes[id] = nil
                known.insert(id)
            } catch CameraFault.response(let code) where code == 0x2009 || code == 0x2019 {
                // 机身可能先发事件再写完目录，或仍在写卡。保留接收状态，留给下一次轮询。
                continue
            }
        }
    }

    func setAuto(_ enabled: Bool) {
        monitor?.cancel()
        pendingEvents = []
        pendingSizes.removeAll()
        known = []
        hasBaseline = false
        auto = false
        if enabled && online { watch(previous: nil) }
        updateIdleTimer()
    }

    private func watch(previous: Set<UInt32>?) {
        guard let session else { return }
        auto = true
        updateIdleTimer()
        monitor = Task {
            do {
                if let previous { known = previous }
                else {
                    let initial = try await session.handles()
                    try Task.checkCancellation()
                    // 开启接收后、读取首个文件列表期间到达的拍摄事件仍属于新片。
                    known = Set(initial).subtracting(pendingEvents)
                }
                hasBaseline = true
                var poll = previous == nil ? ContinuousClock.now.advanced(by: .seconds(5)) : .now
                while !Task.isCancelled {
                    try await Task.sleep(for: .milliseconds(220))
                    if downloading || !foreground { continue }
                    if !pendingEvents.isEmpty {
                        let ids = pendingEvents
                        pendingEvents.removeAll()
                        try await acceptNew(ids, camera: session)
                    } else if !loading && ContinuousClock.now >= poll {
                        do {
                            let ids = try await session.handles()
                            try Task.checkCancellation()
                            let current = Set(ids)
                            try await acceptNew(current, camera: session)
                            known.formIntersection(current)
                            pendingSizes = pendingSizes.filter { current.contains($0.key) }
                        } catch CameraFault.response(0x2019) { /* 下次查询 */ }
                        poll = ContinuousClock.now.advanced(by: .seconds(5))
                    }
                }
            } catch {
                guard !Task.isCancelled, self.session === session else { return }
                if let fault = error as? CameraFault, fault == .lost || fault == .timeout { lost(generation); return }
                auto = false
                updateIdleTimer()
                library.alert = "边拍边传已暂停。\n" + error.localizedDescription
            }
        }
    }

    func enqueue(_ selected: [CameraFile], show: Bool = true) {
        for photo in selected {
            if let i = jobs.firstIndex(where: { $0.id == photo.key }) {
                if jobs[i].state != .downloading { jobs[i].state = .queued }
            } else { jobs.append(Job(file: photo)) }
        }
        if show { queueVisible = true }
        saveQueue()
        startNext()
    }

    func pauseAll() {
        recovery?.resume = []
        for i in jobs.indices where jobs[i].state == .queued || jobs[i].state == .downloading { jobs[i].state = .paused }
        transfer?.cancel()
    }

    func resumeAll() {
        guard online else { return }
        for i in jobs.indices where !jobs[i].state.finished && jobs[i].state != .downloading { jobs[i].state = .queued }
        startNext()
    }

    func clearCompleted() { jobs.removeAll { $0.state.finished } }

    func releasePreviews() async {
        thumbs.removeAllObjects()
        await session?.releasePreviews()
    }

    func remove(_ job: Job) {
        guard job.id != activeKey else { return }
        recovery?.resume.remove(job.id)
        jobs.removeAll { $0.id == job.id }
        try? FileManager.default.removeItem(at: job.file.partial)
        try? FileManager.default.removeItem(at: job.file.partial.appendingPathExtension("offset"))
        saveQueue()
    }

    private func report(_ bytes: Int, for key: String, committed: Bool) {
        guard activeKey == key else { return }
        let now = ContinuousClock.now
        if !committed && now - lastUIUpdate < .milliseconds(180) { return }
        lastUIUpdate = now
        guard let index = jobs.firstIndex(where: { $0.id == key }) else { return }
        jobs[index].bytes = bytes
        if initialOffset == nil || bytes < (initialOffset ?? 0) {
            initialOffset = bytes
            transferStarted = now
            transferRate = nil
        }
        let elapsed = (now - transferStarted).components
        let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) * 1e-18
        if let start = initialOffset, seconds >= 0.3 && bytes > start && !simulated {
            let rate = Double(bytes - start) / seconds
            transferRate = rate >= 1_000_000 ? String(format: "%.1f MB/s", rate / 1_000_000)
                                             : String(format: "%.0f KB/s", rate / 1000)
        }
    }

    private func alreadySaved(_ entry: CameraFile) -> Bool {
        guard !simulated, info?.identity.isEmpty == false, !entry.dateString.isEmpty else { return false }
        if entry.movie {
            return library.movies.contains { $0.importedFrom == entry.key && $0.bytes == Int64(entry.size) &&
                $0.url.holdsOriginal(bytes: $0.bytes) }
        }
        return library.shots.contains { shot in
            guard shot.importedFrom == entry.key, shot.bytes == Int64(entry.size) else { return false }
            return shot.original.holdsOriginal(bytes: shot.bytes)
        }
    }

    private func startNext() {
        guard let session, online, foreground, activeKey == nil else { return }
        var skipped = false
        for i in jobs.indices where jobs[i].state == .queued {
            guard alreadySaved(jobs[i].file) else { break }
            jobs[i].bytes = Int(jobs[i].file.size)
            jobs[i].state = .duplicate
            skipped = true
        }
        if skipped { saveQueue() }
        guard let index = jobs.firstIndex(where: { $0.state == .queued }) else { return }
        let job = jobs[index]
        let id = generation
        let demo = simulated
        jobs[index].state = .downloading
        activeKey = job.id
        updateIdleTimer()
        initialOffset = nil
        transferRate = nil
        lastUIUpdate = .now
        transfer = Task { [self] in
            defer {
                activeKey = nil
                transferRate = nil
                finishBackground()
                startNext()
                updateIdleTimer()
            }
            do {
                let temp = try await session.download(job.file, activity: { [weak self] value in
                    await self?.report(value, for: job.id, committed: false)
                }, progress: { [weak self] value in
                    await self?.report(value, for: job.id, committed: true)
                })
                try Task.checkCancellation()
                if let transferRate, !demo { lastTransferRate = transferRate }
                let isNew: Bool
                if job.file.movie {
                    isNew = try await library.addMovie(temp,name:job.file.name,key:job.id,downloaded:true)
                } else {
                    isNew = try await library.add(temp,name:job.file.name,origin:demo ? .sample : .camera,key:job.id,date:job.file.date).isNew
                }
                try? FileManager.default.removeItem(at: temp)
                if let i = jobs.firstIndex(where: { $0.id == job.id }) {
                    jobs[i].state = isNew ? .saved : .duplicate
                }
                saveQueue()
                if !queueVisible { library.toast(isNew ? "已传入 \(job.file.name)" : "已跳过重复文件") }
            } catch {
                if let fault = error as? CameraFault, fault == .lost || fault == .timeout {
                    lost(id)
                } else if let i = jobs.firstIndex(where: { $0.id == job.id }), jobs[i].state == .downloading {
                    jobs[i].state = Task.isCancelled ? .paused : .failed(error.localizedDescription)
                }
            }
        }
    }

    func readSettings() async {
        guard let info, let session, !parametersBusy else { return }
        parametersBusy = true
        defer { if self.session === session { parametersBusy = false } }
        var list = [CameraSetting]()
        for code: UInt16 in [0x5007, 0xD100, 0x500D, 0x500F, 0x5010, 0x5005, 0x500E, 0x500A, 0x500B, 0x5001] {
            do { try await waitForSlot(session) } catch { return }
            if code == 0x500D, list.contains(where: { $0.id == 0xD100 && $0.writable }) { continue }
            if info.properties.contains(code), let setting = try? await session.setting(code) {
                if code == 0x500D { list.removeAll { $0.id == 0xD100 } }
                list.append(setting)
            }
        }
        guard self.session === session else { return }
        settings = list
    }

    func change(_ setting: CameraSetting, to value: Int64) {
        guard let session, !parametersBusy else { return }
        parametersBusy = true
        Task {
            do {
                let actual = try await session.set(setting.id, value: value)
                guard self.session === session else { return }
                library.toast("已设置\(setting.label) \(actual.format(actual.current))")
            } catch { if self.session === session { remoteError = error.localizedDescription } }
            guard self.session === session else { return }
            parametersBusy = false
            await readSettings()
        }
    }

    func preparingShots(_ active: Bool) {
        if active { previewShot?.cancel(); recentCapture = nil }
        shooting = active
        updateIdleTimer()
    }

    func resetCapture() {
        previewShot?.cancel()
        previewShot = nil
        recentCapture = nil
        preparingShots(false)
    }

    // 返回是否能安排拍后回看，未获取到快门前目录不影响发出单次快门。
    func shoot(review: Bool = false) async throws -> Bool {
        guard let session, online, foreground else { throw CameraFault.lost }
        previewShot?.cancel()
        recentCapture = nil
        var baseline: Set<UInt32>?
        if review, !downloading, let info, info.operations.isSuperset(of:[0x1004,0x1007,0x1008]),
           !info.operations.isDisjoint(with:[0x100a,0x90c4]), let ids = try? await session.handles() {
            baseline = Set(ids)
        }
        try Task.checkCancellation()
        guard self.session === session, foreground else { throw CancellationError() }
        try await session.shutter()
        try Task.checkCancellation()
        guard review, let baseline, self.session === session, foreground else { return false }
        previewShot = Task {
            for _ in 0..<7 {
                do {
                    try await Task.sleep(for:.milliseconds(650))
                    guard self.session === session, foreground else { return }
                    if downloading || inspecting != nil { continue }
                    if let shot = try await session.latestPhoto(since:baseline), self.session === session, !Task.isCancelled {
                        recentCapture = shot
                        return
                    }
                } catch is CancellationError { return }
                catch { continue }
            }
            if !Task.isCancelled, self.session === session { library.toast("未读到新缩略图，请在相机相册确认") }
        }
        return true
    }

    func focus(at point: CGPoint) {
        guard let session, live, foreground, !shooting, !downloading else { return }
        guard let area = focusArea, info?.operations.contains(0x9205)==true else {
            library.toast("机身未提供可用的触控对焦区域")
            return
        }
        focusTask?.cancel()
        let token = liveID
        focusPoint = point
        focusTask = Task {
            defer { if !Task.isCancelled && token==liveID { focusPoint = nil } }
            do {
                let driven = try await session.moveFocus(point,area:area)
                guard !Task.isCancelled,token==liveID else { return }
                if !driven { library.toast("已移动对焦区，请在机身确认合焦") }
                try await Task.sleep(for:.milliseconds(1300))
            } catch is CancellationError { }
            catch { if !Task.isCancelled && token==liveID { remoteError = error.localizedDescription } }
        }
    }

    func focus() {
        guard let session else { return }
        Task {
            do { _ = try await session.call(0x90C1); library.toast("已发送自动对焦指令") }
            catch { remoteError = error.localizedDescription }
        }
    }

    func startLive() {
        guard let session, info?.live == true, !live else { return }
        live = true
        updateIdleTimer()
        let token = UUID()
        liveID = token
        preview = Task {
            do {
                _ = try await session.call(0x9201)
                try await Task.sleep(for: .milliseconds(350))
                var busy = 0
                while !Task.isCancelled {
                    if downloading { try await Task.sleep(for: .milliseconds(250)); continue }
                    do {
                        let packet = try await session.viewfinder()
                        try Task.checkCancellation()
                        guard let image = UIImage(data:packet.jpeg) else { throw CameraFault.invalid }
                        let area = image.imageOrientation == .up ? LiveArea.read(packet.header,jpeg:image.size) : nil
                        if area != focusArea { focusArea = area }
                        frame = image
                        busy = 0
                    } catch CameraFault.response(0x2019) where busy < 12 { busy += 1 }
                    try await Task.sleep(for: .milliseconds(120))
                }
            } catch {
                if !Task.isCancelled, liveID == token {
                    remoteError = error.localizedDescription
                    stopLive()
                }
            }
        }
    }

    func stopLive() {
        guard live else { return }
        preview?.cancel()
        liveID = UUID()
        focusTask?.cancel()
        focusPoint = nil
        focusArea = nil
        live = false
        updateIdleTimer()
        frame = nil
        if let session { Task { _ = try? await session.call(0x9202) } }
    }
}
