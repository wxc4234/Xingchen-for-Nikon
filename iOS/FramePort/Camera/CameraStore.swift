import SwiftUI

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
    @Published var remoteError: String?
    @Published var galleryError: String?
    @Published var queueVisible = false
    @Published var host = UserDefaults.standard.string(forKey: "cameraHost") ?? "192.168.1.1"
    @Published var autoFormat = TransferFormat(rawValue: UserDefaults.standard.string(forKey: "autoFormat") ?? "") ?? .raw {
        didSet { UserDefaults.standard.set(autoFormat.rawValue, forKey: "autoFormat") }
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
    @Published private var activeKey: String?
    private var generation = UUID()
    private var listID = UUID()
    private var liveID = UUID()
    private let createSession: (String) -> CameraSession
    private let queueURL: URL?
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

    private struct Recovery {
        let device: CameraInfo
        let address: String
        var resume: Set<String>
        let watch: Bool
        let previous: Set<UInt32>?
    }

    var reconnecting: Bool { recovery != nil }

    var online: Bool { info != nil }
    var pending: Int { jobs.filter { !$0.state.finished }.count }
    var more: Bool { !remaining.isEmpty }
    var downloading: Bool { activeKey != nil }
    var battery: String? { settings.first { $0.id == 0x5001 }.map { $0.format($0.current) } }

    init(library: Library, queueURL: URL? = nil, createSession: @escaping (String) -> CameraSession = CameraSession.init(host:)) {
        self.library = library
        self.queueURL = queueURL
        self.createSession = createSession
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

    func connect(demo: Bool = false) {
        guard session == nil, !connecting else { return }
        host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard demo || CameraAddress.valid(host) else { message = "请输入相机的局域网 IPv4 地址。"; return }
        recentRetries = []
        open(demo: demo)
    }

    private func open(demo: Bool) {
        connecting = true
        if recovery == nil { message = nil }
        let current = UUID()
        generation = current
        simulated = demo
        let address = recovery?.address ?? host
        let camera = demo ? CameraSession(command: DemoWire(), event: DemoWire()) : createSession(address)
        session = camera
        let guid = UserDefaults.standard.string(forKey: "ptpGuid").flatMap(UUID.init(uuidString:)) ?? UUID()
        UserDefaults.standard.set(guid.uuidString, forKey: "ptpGuid")
        linkTask = Task { [self] in
            do {
                let device = try await camera.begin(guid: guid, objectAdded: { [weak self] id in
                    await self?.noticed(id, on: current)
                }, disconnected: { [weak self] in
                    await self?.lost(current)
                })
                guard generation == current else { return }
                let plan = recovery
                if let plan, device.model != plan.device.model || device.identity != plan.device.identity {
                    disconnect(abrupt: true)
                    message = "这不是刚才的相机，已保留暂停的任务。请确认 Wi-Fi 后重新连接。"
                    return
                }
                info = device
                connecting = false
                message = nil
                recovery = nil
                if !demo { UserDefaults.standard.set(address, forKey: "cameraHost") }
                if let plan {
                    for i in jobs.indices where plan.resume.contains(jobs[i].id) && jobs[i].state == .paused {
                        jobs[i].state = .queued
                    }
                    library.toast(plan.resume.isEmpty ? "已重新连接" : "已重新连接，继续传图")
                    startNext()
                    if plan.watch { watch(previous: plan.previous) }
                } else { library.toast("已连接 \(device.model)") }
                refresh()
                if !demo { maintainLink(current, camera: camera) }
                await readSettings()
            } catch {
                guard generation == current else { return }
                let plan = recovery
                disconnect(abrupt: true)
                if let plan, let fault = error as? CameraFault,
                   [.timeout, .lost, .refused, .response(0x2019)].contains(fault) {
                    schedule(plan)
                } else { message = error.localizedDescription }
            }
        }
    }

    private func noticed(_ object: UInt32, on id: UUID) {
        guard generation == id, auto, object != 0, object != .max, pendingEvents.count < 100 else { return }
        pendingEvents.insert(object)
    }

    private func lost(_ id: UUID) {
        guard id == generation else { return }
        var plan = recovery
        if let info, !simulated, !info.identity.isEmpty {
            let running = jobs.filter { $0.state == .downloading || $0.state == .queued }
            plan = Recovery(device: info, address: host, resume: Set(running.map(\.id)),
                            watch: auto, previous: hasBaseline ? known : nil)
        }
        disconnect(abrupt: true)
        if let plan { schedule(plan) }
        else { message = CameraFault.lost.localizedDescription }
    }

    private func schedule(_ plan: Recovery) {
        let delays = [600, 1600, 3500, 7000]
        // 即使每次握手都成功、第一段数据却立刻断开，也限制短时间内的循环重连。
        recentRetries.removeAll { ContinuousClock.now - $0 > .seconds(100) }
        guard recentRetries.count < delays.count else {
            message = "暂时连不上原相机，已保留进度。请唤醒机身并确认 Wi-Fi 后重试。"
            library.toast("重连暂停，已保留传输进度")
            return
        }
        recovery = plan
        connecting = true
        guard foreground else { message = "回到前台后会自动重连"; return }
        let phase = generation
        let attempt = recentRetries.count
        message = "连接中断，正在重连 \(attempt + 1)/\(delays.count)"
        linkTask = Task {
            do { try await Task.sleep(for: .milliseconds(delays[attempt])) }
            catch { return }
            guard foreground, phase == generation, recovery != nil else { return }
            recentRetries.append(.now)
            open(demo: false)
        }
    }

    private func maintainLink(_ id: UUID, camera: CameraSession) {
        health?.cancel()
        health = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(12)) } catch { return }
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
            if let recovery, session == nil { schedule(recovery); return }
            if let session, online {
                startNext()
                if !downloading && !simulated {
                    let id = generation
                    Task { await probe(session, id: id) }
                }
            }
        } else {
            stopLive()
            if recovery != nil && session == nil { linkTask?.cancel() }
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
        UIApplication.shared.isIdleTimerDisabled = foreground && downloading
    }

    func disconnect(abrupt: Bool = false) {
        generation = UUID()
        recovery = nil
        linkTask?.cancel()
        health?.cancel()
        listTask?.cancel()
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
        simulated = false
        message = nil
        files = []
        settings = []
        remaining = []
        live = false
        liveID = UUID()
        frame = nil
        loading = false
        parametersBusy = false
        galleryError = nil
        remoteError = nil
    }

    // 选中的原片优先，缩略图、参数刷新和轮询不用抢同一个 PTP 命令通道。
    private func waitForSlot(_ camera: CameraSession) async throws {
        while downloading || !foreground {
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

    func refresh(next: Bool = false) {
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
                        photo.thumb = try await thumbnail(for: photo, camera: session)
                        try Task.checkCancellation()
                        if let index = files.firstIndex(where: { $0.id == id }) { files[index] = photo }
                        else { files.append(photo) }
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
                if var item = try await camera.file(id) {
                    try Task.checkCancellation()
                    if !files.contains(where: { $0.id == id }) { files.insert(item, at: 0) }
                    if simulated || autoFormat.includes(item) { enqueue([item], show: false) }
                    known.insert(id)
                    item.thumb = try await thumbnail(for: item, camera: camera)
                    try Task.checkCancellation()
                    if let i = files.firstIndex(where: { $0.key == item.key }) { files[i] = item }
                }
                known.insert(id)
            } catch CameraFault.response(0x2009) {
                // 机身可能先发事件再写完目录，留给下一次轮询重试。
                continue
            }
        }
    }

    func setAuto(_ enabled: Bool) {
        monitor?.cancel()
        pendingEvents = []
        known = []
        hasBaseline = false
        auto = false
        if enabled && online { watch(previous: nil) }
    }

    private func watch(previous: Set<UInt32>?) {
        guard let session else { return }
        auto = true
        monitor = Task {
            do {
                if let previous { known = previous }
                else {
                    let initial = try await session.handles()
                    try Task.checkCancellation()
                    known = Set(initial)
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
                        } catch CameraFault.response(0x2019) { /* 下次查询 */ }
                        poll = ContinuousClock.now.advanced(by: .seconds(5))
                    }
                }
            } catch {
                guard !Task.isCancelled, self.session === session else { return }
                if let fault = error as? CameraFault, fault == .lost || fault == .timeout { lost(generation); return }
                auto = false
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
        return library.shots.contains { shot in
            guard shot.importedFrom == entry.key, shot.bytes == Int64(entry.size) else { return false }
            return (try? shot.original.resourceValues(forKeys: [.fileSizeKey]).fileSize) == Int(entry.size)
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
                let saved = try await library.add(temp, name: job.file.name, origin: demo ? .sample : .camera, key: job.id, date: job.file.date)
                try? FileManager.default.removeItem(at: temp)
                if let i = jobs.firstIndex(where: { $0.id == job.id }) {
                    jobs[i].state = saved.isNew ? .saved : .duplicate
                }
                saveQueue()
                if !queueVisible { library.toast(saved.isNew ? "已传入 \(job.file.name)" : "已跳过重复照片") }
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

    func shoot() async throws {
        guard let session, online else { throw CameraFault.lost }
        try await session.shutter()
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
                        let data = try await session.liveFrame()
                        try Task.checkCancellation()
                        guard let image = UIImage(data: data) else { throw CameraFault.invalid }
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
        live = false
        frame = nil
        if let session { Task { _ = try? await session.call(0x9202) } }
    }
}
