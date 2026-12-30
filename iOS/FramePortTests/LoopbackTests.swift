import XCTest
import Network
@testable import FramePort

private actor BatchTrace {
    enum Intervention { case ok, busy, cut, reject }
    var starts = [UInt32: [Int]]()
    var cut = false
    var busy = false
    var reject = false
    var sessions = 0
    var commands = [UInt16]()
    let swap: Bool
    let injectProblems: Bool
    var bytesRead = [UInt32: Int]()
    init(swap: Bool, injectProblems: Bool = true) {
        self.swap = swap
        self.injectProblems = injectProblems
    }
    func identify() -> String {
        sessions += 1
        return swap && sessions > 1 ? "NEXT" : "PEER"
    }
    func record(_ code: UInt16) { commands.append(code) }
    func read(_ key: UInt32, offset: Int, count: Int) -> Intervention {
        starts[key, default: []].append(offset)
        bytesRead[key, default: 0] += count
        if !injectProblems { return .ok }
        if key == 3 && !busy { busy = true; return .busy }
        if key == 2 && offset > 0 && !cut { cut = true; return .cut }
        if key == 1 && count > 2 * 1024 * 1024 { reject = true; return .reject }
        return .ok
    }
}

// 先发 ObjectAdded，首张目录快照已包含新片，但长度要到下一轮查询才有效。
private actor LateWrite {
    private weak var events: LoopbackPeer?
    private var lists = 0
    private(set) var lengths = [UInt32: [Int]]()

    func listen(_ peer: LoopbackPeer) { events = peer }
    func handles() async throws -> Data {
        lists += 1
        if lists == 2 {
            guard let events else { throw CameraFault.lost }
            for id: UInt32 in [42, 43] {
                var event = Data()
                event.put(UInt16(0x4002))
                event.put(UInt32.max)
                event.put(id)
                try await events.send(.frame(8, event))
            }
            try await Task.sleep(for: .milliseconds(180))
        }
        let keys: [UInt32] = lists == 1 ? [1, 2, 3] : [1, 2, 3, 42, 43]
        var payload = Data()
        payload.put(UInt32(keys.count))
        for key in keys { payload.put(key) }
        return payload
    }

    func reported(_ key: UInt32, bytes: Int) -> Int {
        let value = lengths[key] == nil && key >= 42 ? 0 : bytes
        lengths[key, default: []].append(value)
        return value
    }
}

// 只监听测试模拟器本机。将一张可选的真实 NEF 封进 PTP/IP 包，拆开发送长度头、Data 和 EndData。
private final class LoopbackPeer: @unchecked Sendable {
    let connection: NWConnection
    let sample: Data
    let demo = DemoWire()
    let batch: [UInt32: Data]
    let trace: BatchTrace?

    let movie: Data?
    let lateWrite: LateWrite?
    init(_ connection: NWConnection, _ sample: Data, batch: [UInt32: Data] = [:], trace: BatchTrace? = nil, movie: Data? = nil, lateWrite: LateWrite? = nil) {
        self.lateWrite = lateWrite
        self.movie = movie
        self.connection = connection
        self.sample = sample
        self.batch = batch
        self.trace = trace
    }

    func read(_ size: Int) async throws -> Data {
        guard size != 0 else { return Data() }
        var result = Data()
        while result.count < size {
            let n = size - result.count
            let bytes: Data = try await withCheckedThrowingContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: n) { bytes, _, _, error in
                    if let bytes, !bytes.isEmpty, error == nil { continuation.resume(returning: bytes) }
                    else { continuation.resume(throwing: CameraFault.lost) }
                }
            }
            result.append(bytes)
        }
        return result
    }

    func send(_ bytes: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: bytes, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            })
        }
    }

    private func respond(_ id: UInt32, with bytes: Data) async throws {
        var size = Data()
        size.put(id)
        size.put(UInt64(bytes.count))
        let start = Data.frame(9, size)
        try await send(start.prefix(3))
        try await send(start.dropFirst(3))
        let split = min(4096, bytes.count / 2)
        var a = Data()
        a.put(id)
        a.append(bytes.prefix(split))
        try await send(.frame(10, a))
        var b = Data()
        b.put(id)
        b.append(bytes.dropFirst(split))
        var response = Data()
        response.put(UInt16(0x2001))
        response.put(id)
        try await send(Data.frame(12, b) + Data.frame(7, response))
    }

    func serve() async {
        defer { connection.cancel() }
        do {
            while true {
                let header = try await read(8)
                var h = Reader(header)
                let length = try h.number(UInt32.self)
                let kind = try h.number(UInt32.self)
                guard (8...1024).contains(length) else { return }
                let payload = try await read(Int(length) - 8)
                var serial: String?
                if kind == 14 { continue }
                if kind == 6 {
                    var r = Reader(payload)
                    guard try r.number(UInt32.self) == 1 else { return }
                    let code = try r.number(UInt16.self)
                    let id = try r.number(UInt32.self)
                    await trace?.record(code)
                    if code == 0x1001 { serial = await trace?.identify() }
                    if code == 0x1007, let lateWrite {
                        try await respond(id, with: lateWrite.handles())
                        continue
                    }
                    if code == 0x1008 {
                        let key = try r.number(UInt32.self)
                        let clip = key == 43 ? movie : nil
                        let sample = clip ?? batch[key] ?? self.sample
                        var entry = Data()
                        entry.put(UInt32(1))
                        entry.put(UInt16(clip == nil ? 0x3800 : 0x300D))
                        entry.put(UInt16(0))
                        let bytes = await lateWrite?.reported(key, bytes: sample.count) ?? sample.count
                        entry.put(UInt32(bytes))
                        entry.append(Data(count: 40))
                        let title = lateWrite != nil ? "FRAME.JPG" : batch.isEmpty ? "SAMPLE.NEF" : "BATCH_\(key).NEF"
                        for s in [clip == nil ? title : "CLIP.MP4", "20241208T165315"] {
                            entry.put(UInt8(s.utf16.count + 1))
                            for word in (s + "\0").utf16 { entry.put(word) }
                        }
                        try await respond(id, with: entry)
                        continue
                    }
                    if code == 0x101B {
                        let key = try r.number(UInt32.self)
                        let sample = (key == 43 ? movie : nil) ?? batch[key] ?? self.sample
                        let offset = Int(try r.number(UInt32.self))
                        let count = Int(try r.number(UInt32.self))
                        guard offset + count <= sample.count else { return }
                        if let trace {
                            let action = await trace.read(key, offset: offset, count: count)
                            if action == .cut {
                                var start = Data()
                                start.put(id)
                                start.put(UInt64(count))
                                var fragment = Data()
                                fragment.put(id)
                                fragment.append(sample.subdata(in: offset..<(offset + min(600_000, count))))
                                try await send(Data.frame(9, start) + Data.frame(10, fragment))
                                return
                            }
                            if action != .ok {
                                var status = Data()
                                status.put(UInt16(action == .busy ? 0x2019 : 0x201D))
                                status.put(id)
                                try await send(.frame(7, status))
                                continue
                            }
                        }
                        // 每次分段请求加入固定响应时间，便于比较相同文件与相同延迟下的往返次数。
                        try await Task.sleep(for: .milliseconds(35))
                        try await respond(id, with: sample.subdata(in: offset..<(offset + count)))
                        continue
                    }
                }
                try await demo.send(header + payload)
                while true {
                    let head = try await demo.read(8, waitingForEvent: false)
                    var r = Reader(head)
                    let len = Int(try r.number(UInt32.self))
                    let type = try r.number(UInt32.self)
                    var body = try await demo.read(len - 8, waitingForEvent: false)
                    if let serial, let pattern = "DEMO".data(using: .utf16LittleEndian),
                       let range = body.range(of: pattern), let value = serial.data(using: .utf16LittleEndian) {
                        body.replaceSubrange(range, with: value)
                    }
                    try await send(head + body)
                    if type == 4 {
                        if let lateWrite {
                            await lateWrite.listen(self)
                            break
                        }
                        var added = Data()
                        added.put(UInt16(0x4002))
                        added.put(UInt32.max)
                        added.put(UInt32(42))
                        try await send(Data.frame(13) + Data.frame(8, added))
                    }
                    if [2, 4, 7].contains(type) { break }
                }
            }
        } catch { return }
    }
}

final class LoopbackTests: XCTestCase {
    // 每个用例使用独立的本机临时端口，与其他平台的模拟相机隔离。等待异步取消完成。
    private func closeAfterTest(_ listener: NWListener) {
        addTeardownBlock {
            await withCheckedContinuation { (end: CheckedContinuation<Void, Never>) in
                listener.stateUpdateHandler = { state in
                    if case .cancelled = state { end.resume() }
                }
                listener.cancel()
            }
        }
    }

    func testSlowProgressSurvivesThenTimeout() async throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params)
        closeAfterTest(listener)
        let ready = expectation(description: "slow local sender")
        listener.stateUpdateHandler = { state in if case .ready = state { ready.fulfill() } }
        let queue = DispatchQueue(label: "FramePort.test.slow")
        let part = Data(repeating: 97, count: 8192)
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            Task {
                let peer = LoopbackPeer(connection, Data())
                do {
                    for _ in 0..<11 {
                        try await Task.sleep(for: .seconds(2))
                        try await peer.send(part)
                    }
                    // 保持 TCP 打开，再故意停止发送，必须能识别真实卡住的传输。
                    _ = try await peer.read(1)
                } catch { connection.cancel() }
            }
        }
        listener.start(queue: queue)
        await fulfillment(of: [ready], timeout: 5)
        let port = try XCTUnwrap(listener.port)
        let wire = CameraTCP(host: "127.0.0.1", port: port)
        defer { wire.stop() }
        wire.start()
        let start = ContinuousClock.now
        let bytes = try await wire.read(part.count * 11, waitingForEvent: false)
        XCTAssertEqual(bytes, Data(repeating: 97, count: part.count * 11))
        XCTAssertGreaterThan(ContinuousClock.now - start, .seconds(20))
        let stalled = ContinuousClock.now
        do { _ = try await wire.read(8, waitingForEvent: false); XCTFail("空闲超时不应返回数据") }
        catch {
            XCTAssertEqual(error as? CameraFault, .timeout)
            XCTAssertGreaterThan(ContinuousClock.now - stalled, .seconds(19))
        }
    }

    @MainActor
    func testAutoTransferWaitsForFinalSize() async throws {
        let path = URL.documentsDirectory.appending(path: "FramePortFixtures/Clip.mp4")
        guard FileManager.default.fileExists(atPath: path.path) else { throw XCTSkip("请提供 Clip.mp4") }
        let video = try Data(contentsOf: path)
        let picture = try Data(contentsOf: XCTUnwrap(Demo.Coast.url))
        for mode in [TransferFormat.all, .movies] {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
            let listener = try NWListener(using: params)
            closeAfterTest(listener)
            let ready = expectation(description: "接收机身写卡事件")
            listener.stateUpdateHandler = { state in if case .ready = state { ready.fulfill() } }
            let queue = DispatchQueue(label: "FramePort.test.lateWrite")
            let writing = LateWrite(), trace = BatchTrace(swap: false, injectProblems: false)
            listener.newConnectionHandler = { connection in
                connection.start(queue: queue)
                Task { await LoopbackPeer(connection, picture, trace: trace, movie: video, lateWrite: writing).serve() }
            }
            listener.start(queue: queue)
            await fulfillment(of: [ready], timeout: 5)
            let port = try XCTUnwrap(listener.port)
            let catalog = try Paths.temporary("catalog.json")
            let library = Library(catalog: catalog)
            let suite = UUID().uuidString
            let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
            let store = CameraStore(library: library, preferences: prefs, createSession: { _ in
                CameraSession(command: CameraTCP(host: "127.0.0.1", port: port), event: CameraTCP(host: "127.0.0.1", port: port))
            })
            defer {
                store.disconnect(abrupt: true)
                prefs.removePersistentDomain(forName: suite)
                for file in library.shots.map(\.original) + library.movies.map(\.url) {
                    try? FileManager.default.removeItem(at: file)
                }
                try? FileManager.default.removeItem(at: catalog.deletingLastPathComponent())
            }
            store.connect(remember: false)
            try await waitFor { store.files.count == 3 && !store.loading }
            store.autoFormat = mode
            store.setAuto(true)
            try await waitFor { store.files.count == 5 && store.jobs.first?.state == .saved }
            let lengths = await writing.lengths
            XCTAssertEqual(lengths[42]?.prefix(2).map { $0 }, [0, picture.count])
            XCTAssertEqual(lengths[43]?.prefix(2).map { $0 }, [0, video.count])
            XCTAssertEqual(store.jobs.map(\.file.id), mode == .movies ? [43] : [42])
            XCTAssertEqual(library.movies.count, mode == .movies ? 1 : 0)
            XCTAssertEqual(library.shots.count, mode == .movies ? 0 : 1)
            let file = try XCTUnwrap(library.movies.first?.url ?? library.shots.first?.original)
            XCTAssertEqual(try Data(contentsOf: file), mode == .movies ? video : picture)
            print("Late write auto", mode.autoTitle, "received", store.jobs.map(\.file.id), "lengths", lengths)
        }
    }

    @MainActor func testBatchRecovery() async throws { try await batch(swap: false) }
    @MainActor func testChangedBodyBlocksResume() async throws { try await batch(swap: true) }

    @MainActor private func waitFor(_ condition: () -> Bool) async throws {
        let start = ContinuousClock.now
        while !condition() {
            if ContinuousClock.now - start > .seconds(14) { throw Note("等待相机测试状态超时") }
            try await Task.sleep(for: .milliseconds(15))
        }
    }

    // 三张不同的原片。第三张先遇到相机忙，第二张在半包时断网，第一张手动暂停且不支持大分段。
    @MainActor private func batch(swap: Bool) async throws {
        let folder = URL.documentsDirectory.appending(path: "FramePortFixtures")
        let names = ["DSC_0060_DX_Lossless.NEF", "DSC_0061_DX_HE_Star.NEF", "DSC_0062_DX_HE.NEF"]
        var samples = [UInt32: Data]()
        for (i, name) in names.enumerated() {
            let url = folder.appending(path: name)
            if FileManager.default.fileExists(atPath: url.path) {
                samples[UInt32(i + 1)] = try Data(contentsOf: url)
            } else {
                let jpeg = try Data(contentsOf: XCTUnwrap(Demo.Summit.url))
                samples[UInt32(i + 1)] = jpeg + Data(repeating: UInt8(i), count: 6_000_000)
            }
        }
        let batch = samples
        let trace = BatchTrace(swap: swap)
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params)
        closeAfterTest(listener)
        let ready = expectation(description: "batch listener")
        listener.stateUpdateHandler = { state in if case .ready = state { ready.fulfill() } }
        let queue = DispatchQueue(label: "FramePort.test.batch")
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            Task { await LoopbackPeer(connection, Data(), batch: batch, trace: trace).serve() }
        }
        listener.start(queue: queue)
        await fulfillment(of: [ready], timeout: 5)
        let port = try XCTUnwrap(listener.port)
        let index = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let tasks = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let library = Library(catalog: index)
        let wifi = CameraWiFiDouble()
        let network = CameraNetwork(ssid: "Z50II_TEST", password: "Sample-Only")
        let store = CameraStore(library: library, queueURL: tasks, wifi: wifi, vault: .init(account: UUID().uuidString),
                                createSession: { _ in CameraSession(command: CameraTCP(host: "127.0.0.1", port: port), event: CameraTCP(host: "127.0.0.1", port: port)) })
        defer {
            store.disconnect(abrupt: true)
            let fm = FileManager.default
            for item in library.shots { try? fm.removeItem(at: item.original) }
            for job in store.jobs {
                try? fm.removeItem(at: job.file.partial)
                try? fm.removeItem(at: job.file.partial.appendingPathExtension("offset"))
            }
            try? fm.removeItem(at: tasks)
            try? fm.removeItem(at: index)
        }
        store.connect(network: network, remember: false)
        try await waitFor { store.files.count == 3 }
        XCTAssertEqual(store.info?.serial, "PEER")
        let startup = await trace.commands
        let firstPreview = try XCTUnwrap(startup.firstIndex(of: 0x100A))
        XCTAssertLessThan(firstPreview, startup.firstIndex(of: 0x1014) ?? startup.count)
        XCTAssertNotNil(store.connectionTime)
        XCTAssertNotNil(store.previewTime)
        let items = store.files
        store.applicationActive(false)
        XCTAssertTrue(store.online)
        store.enqueue([items[2]], show: false)
        store.pauseAll()
        store.applicationActive(true)
        store.enqueue(Array(items.prefix(2)), show: false)
        try await waitFor { store.reconnecting }
        // 传输中断后，手机先离开热点。确认只请求一次系统加入，不向错误的网络握手。
        wifi.route = .offline
        try await waitFor { store.waitingForWiFi }
        wifi.route = .other
        try await Task.sleep(for: .milliseconds(750))
        let beforeWake = await trace.sessions
        XCTAssertEqual(beforeWake, 1)
        XCTAssertEqual(wifi.joins, [false])
        XCTAssertTrue(store.reconnecting)
        wifi.route = .ready
        if swap { store.retryAfterWake() }
        let restored = CameraStore(library: library, queueURL: tasks)
        XCTAssertEqual(restored.jobs.map(\.file.id), [1, 2])
        XCTAssertTrue(restored.jobs.allSatisfy { $0.state == .paused })
        XCTAssertFalse(restored.online)
        try await waitFor { !store.connecting }
        let sessions = await trace.sessions
        XCTAssertEqual(sessions, 2)
        XCTAssertEqual(store.jobs.first?.state, .paused)
        if swap {
            XCTAssertFalse(store.online)
            XCTAssertEqual(library.shots.count, 1)
            XCTAssertEqual(store.jobs.last?.state, .paused)
            XCTAssertTrue(store.message?.contains("刚才的相机") == true)
            return
        }
        XCTAssertTrue(store.online)
        try await waitFor { store.pending == 1 }
        let log = await trace.starts
        XCTAssertEqual(log[2]?.filter { $0 == 0 }.count, 1)
        XCTAssertEqual(log[2]?.prefix(4).map { $0 }, [0, 2_097_152, 2_080_768, 2_097_152])
        XCTAssertEqual(log[3]?.filter { $0 == 0 }.count, 2)
        XCTAssertNil(log[1])
        store.resumeAll()
        try await waitFor { store.pending == 0 }
        let rejected = await trace.reject
        XCTAssertTrue(rejected)
        XCTAssertEqual(library.shots.count, 3)
        for item in items {
            let shot = try XCTUnwrap(library.shots.first { $0.importedFrom == item.key })
            XCTAssertEqual(try Data(contentsOf: shot.original), batch[item.id])
            print("BATCH PASS", item.id, shot.bytes, shot.ext)
        }
        let reads = await trace.starts
        store.enqueue(items, show: false)
        XCTAssertTrue(store.jobs.allSatisfy { $0.state == .duplicate })
        let after = await trace.starts
        XCTAssertEqual(reads, after)
        XCTAssertTrue(CameraStore(library: library, queueURL: tasks).jobs.isEmpty)
        let commands = await trace.commands
        XCTAssertTrue(Set(commands).isDisjoint(with: [0x1016, 0x100E, 0x90C1, 0x9207]))
        store.disconnect(abrupt: true)
        try await Task.sleep(for: .milliseconds(750))
        XCTAssertFalse(store.online || store.connecting)
    }

    func testZ50IIPreviewFrameRangesWhenProvided() async throws {
        let folder = URL.documentsDirectory.appending(path: "FramePortFixtures")
        let names = ["DSC_0060_DX_Lossless.NEF", "DSC_0061_DX_HE_Star.NEF", "DSC_0062_DX_HE.NEF"]
        guard names.allSatisfy({ FileManager.default.fileExists(atPath: folder.appending(path: $0).path) }) else {
            throw XCTSkip("未提供可选的三种 Z50II NEF 样片")
        }
        let samples = try Dictionary(uniqueKeysWithValues: names.enumerated().map { i, name in
            (UInt32(i + 1), try Data(contentsOf: folder.appending(path: name)))
        })
        let trace = BatchTrace(swap: false, injectProblems: false)
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: params)
        closeAfterTest(listener)
        let ready = expectation(description: "preview listener")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        let queue = DispatchQueue(label: "FramePort.test.preview")
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            Task { await LoopbackPeer(connection, Data(), batch: samples, trace: trace).serve() }
        }
        listener.start(queue: queue)
        await fulfillment(of: [ready], timeout: 5)
        let port = try XCTUnwrap(listener.port)
        let camera = CameraSession(command: CameraTCP(host: "127.0.0.1", port: port), event: CameraTCP(host: "127.0.0.1", port: port))
        defer { camera.abort() }
        _ = try await camera.begin(guid: UUID(), disconnected: {})
        for key: UInt32 in [1, 2, 3] {
            let file = try await camera.file(key)
            let entry = try XCTUnwrap(file)
            let grid = try await camera.gridPhoto(entry)
            let image = try XCTUnwrap(grid.flatMap { UIImage(data: $0) })
            XCTAssertEqual(image.size.width, 640)
            let medium = try await camera.picture(entry)
            let previewBytes = await trace.bytesRead[key] ?? 0
            XCTAssertEqual(medium.image.size, CGSize(width: 1620, height: 1080))
            XCTAssertEqual(medium.kind, .embedded)
            XCTAssertTrue(medium.finer)
            XCTAssertLessThan(previewBytes, 1_500_000)
            let full = try await camera.picture(entry, fine: true)
            let total = await trace.bytesRead[key] ?? 0
            XCTAssertEqual(full.image.size, CGSize(width: 5568, height: 3712))
            XCTAssertFalse(full.finer)
            XCTAssertLessThan(total, 5_000_000)
            XCTAssertLessThan(total, Int(entry.size) / 2)
            _ = try await camera.picture(entry, fine: true)
            let again = await trace.bytesRead[key]
            XCTAssertEqual(again, total)
            print("CARD PREVIEW", key, "preview", previewBytes, "through zoom", total, "raw", entry.size)
        }
        let commands = await trace.commands
        XCTAssertFalse(commands.contains(0x1009))
    }

    func testFragmentedTCPAndResume() async throws {
        let url = URL.documentsDirectory.appending(path: "FramePortFixtures/DSC_0060_DX_Lossless.NEF")
        let bytes: Data
        if FileManager.default.fileExists(atPath: url.path) {
            bytes = try Data(contentsOf: url)
            print("TCP NEF fixture size", bytes.count)
        } else {
            bytes = Data(repeating: 0xD8, count: 5_000_123)
            print("TCP transport only, synthetic payload", bytes.count)
        }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params)
        closeAfterTest(listener)
        let ready = expectation(description: "local listener")
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.fulfill() }
        }
        let queue = DispatchQueue(label: "FramePort.test.loopback")
        let movie = try? Data(contentsOf:url.deletingLastPathComponent().appending(path:"Clip.mp4"),options:.mappedIfSafe)
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            Task { await LoopbackPeer(connection, bytes, movie:movie).serve() }
        }
        listener.start(queue: queue)
        await fulfillment(of: [ready], timeout: 5)
        let port = try XCTUnwrap(listener.port)
        let camera = CameraSession(command: CameraTCP(host: "127.0.0.1", port: port), event: CameraTCP(host: "127.0.0.1", port: port))
        defer { camera.abort() }
        let events = ProgressLog()
        _ = try await camera.begin(guid: UUID(), objectAdded: { id in await events.append(Int(id)) }, disconnected: {})
        let reply = try await camera.file(42)
        let entry = try XCTUnwrap(reply)
        XCTAssertEqual(entry.partial.pathExtension, "nef")
        XCTAssertTrue(TransferFormat.raw.includes(entry))
        XCTAssertFalse(TransferFormat.rendered.includes(entry))
        try FileManager.default.createDirectory(at: Paths.cache, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: entry.partial) }
        for run in 1...3 {
            try? FileManager.default.removeItem(at: entry.partial)
            let log = ProgressLog()
            let start = ContinuousClock.now
            let received = try await camera.download(entry) { n in await log.append(n) }
            let elapsed = ContinuousClock.now - start
            let positions = await log.all
            if bytes.count == 27_501_049 { XCTAssertLessThan(positions.count - 1, 14) }
            print("PTP BENCH", run, "bytes", bytes.count, "blocks", positions.count - 1, "elapsed", elapsed)
            XCTAssertEqual(try Data(contentsOf: received), bytes)
        }
        let resumePosition = 2_090_122
        try bytes.prefix(resumePosition).write(to: entry.partial)
        let progress = ProgressLog()
        let result = try await camera.download(entry) { n in await progress.append(n) }
        let marks = await progress.all
        XCTAssertEqual(marks.first, resumePosition)
        XCTAssertEqual(marks.last, bytes.count)
        XCTAssertGreaterThan(marks.count, 2)
        XCTAssertEqual(try Data(contentsOf: result), bytes)
        if FileManager.default.fileExists(atPath: url.path) {
            let shot = try await ImportWorker.shared.stage(result, name: entry.name, origin: .camera, date: entry.date)
            defer { try? FileManager.default.removeItem(at: shot.original) }
            XCTAssertTrue(shot.raw)
            XCTAssertEqual(shot.ext, "nef")
            XCTAssertEqual(shot.profile?.mode, RAWProfile.inspect(url).mode)
            XCTAssertTrue(FileManager.default.contentsEqual(atPath: url.path, andPath: shot.original.path))
            print("After network handoff", shot.profile?.mode.rawValue ?? "missing")
        }
        if let movie, movie.count > 1000 {
            let info = try await camera.file(43)
            let video = try XCTUnwrap(info)
            XCTAssertTrue(video.movie)
            XCTAssertEqual(video.partial.pathExtension,"mp4")
            defer { try? FileManager.default.removeItem(at:video.partial) }
            let split = movie.count/2
            try movie.prefix(split).write(to:video.partial)
            let log = ProgressLog()
            let output = try await camera.download(video) { n in await log.append(n) }
            let amounts = await log.all
            XCTAssertEqual(try Data(contentsOf:output),movie)
            XCTAssertEqual(amounts.first,split)
            XCTAssertEqual(amounts.last,movie.count)
            print("PTP movie resumed",split,"to",movie.count,"bytes")
        }
        let receivedEvents = await events.all
        XCTAssertEqual(receivedEvents, [42])
        await camera.end()
    }
}

actor ProgressLog {
    private(set) var all: [Int] = []
    func append(_ n: Int) { all.append(n) }
}
