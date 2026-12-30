import Network
import Foundation

protocol PTPWire: Sendable {
    func send(_ data: Data) async throws
    func read(_ count: Int, waitingForEvent: Bool) async throws -> Data
    func stop()
}

final class CameraTCP: PTPWire, @unchecked Sendable {
    private let connection: NWConnection
    // 以下状态只在 NWConnection 的串行队列上读写。取消后 currentPath 可能已经不可用。
    private var accessDenied = false
    private let queue = DispatchQueue(label: "FramePort.camera.tcp")

    init(host: String, port: NWEndpoint.Port = 15740) {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 4
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        tcp.keepaliveInterval = 4
        tcp.keepaliveCount = 4
        let settings = NWParameters(tls: nil, tcp: tcp)
        settings.prohibitedInterfaceTypes = [.cellular]
        if host != "127.0.0.1" { settings.requiredInterfaceType = .wifi }
        connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: settings)
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            if case .ready = state { self.accessDenied = false }
            else if self.connection.currentPath?.unsatisfiedReason == .localNetworkDenied { self.accessDenied = true }
        }
        connection.start(queue: queue)
    }
    func stop() { connection.cancel() }

    // 超时直接取消这条 TCP 流。丢失响应后继续复用流可能把前一个命令的结果交给下一个命令。
    private func deadline(_ seconds: Int) -> DispatchWorkItem {
        let item = DispatchWorkItem { [weak self] in self?.stop() }
        queue.asyncAfter(deadline: .now() + .seconds(seconds), execute: item)
        return item
    }

    func send(_ data: Data) async throws {
        let timeout = deadline(8)
        let start = ContinuousClock.now
        defer { timeout.cancel() }
        try await withCheckedThrowingContinuation { (resume: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if error != nil && self.accessDenied { resume.resume(throwing: CameraFault.localPermission) }
                else if error != nil { resume.resume(throwing: ContinuousClock.now - start >= .seconds(8) ? CameraFault.timeout : CameraFault.lost) }
                else { resume.resume() }
            })
        }
    }

    func read(_ count: Int, waitingForEvent: Bool) async throws -> Data {
        var bytes = Data()
        if count == 0 { return bytes }
        // 大文件只限制没有进展的时间。持续到达的慢速流可以跨过旧的整包 20 秒上限。
        bytes.reserveCapacity(min(count, 8 * 1024 * 1024))
        while bytes.count < count {
            let needed = min(512 * 1024, count - bytes.count)
            let timeout = waitingForEvent && bytes.isEmpty ? nil : deadline(20)
            let start = ContinuousClock.now
            defer { timeout?.cancel() }
            let chunk: Data = try await withCheckedThrowingContinuation { resume in
                connection.receive(minimumIncompleteLength: 1, maximumLength: needed) { content, _, _, error in
                    guard let content, !content.isEmpty, error == nil else {
                        resume.resume(throwing: ContinuousClock.now - start >= .seconds(20) && !waitingForEvent ? CameraFault.timeout : CameraFault.lost)
                        return
                    }
                    resume.resume(returning: content)
                }
            }
            if bytes.isEmpty && chunk.count == count { return chunk }
            bytes.append(chunk)
        }
        return bytes
    }
}

struct Packet {
    let kind: UInt32
    let payload: Data
    var streamed = 0

    // 大图单次应答也可能超过 100 MB。先验证事务号，再分批落盘，避免同时持有几份原片。
    struct Destination: Sendable {
        let file: FileHandle
        let offset: Int
        let report: @Sendable (Int) async -> Void
    }

    static func next(_ wire: any PTPWire, wait: Bool = false, max: Int = 8_388_608,
                     target: Destination? = nil, transaction: UInt32 = 0, received: Int = 0) async throws -> Packet {
        while true {
            var header = Reader(try await wire.read(8, waitingForEvent: wait))
            let length = Int(try header.number(UInt32.self))
            let kind = try header.number(UInt32.self)
            guard length >= 8, length - 8 <= max else { throw CameraFault.invalid }
            if let target, kind == 10 || kind == 12 {
                guard length >= 12, received + length - 12 <= max - 4 else { throw CameraFault.invalid }
                let prefix = try await wire.read(4, waitingForEvent: false)
                var reader = Reader(prefix)
                guard try reader.number(UInt32.self) == transaction else { throw CameraFault.invalid }
                var left = length - 12
                while left > 0 {
                    let part = try await wire.read(min(left, 256 * 1024), waitingForEvent: false)
                    try target.file.write(contentsOf: part)
                    left -= part.count
                    await target.report(target.offset + received + length - 12 - left)
                }
                return Packet(kind: kind, payload: prefix, streamed: length - 12)
            }
            let body = try await wire.read(length - 8, waitingForEvent: false)
            if kind == 13 {
                try await wire.send(.frame(14))
            } else if kind != 14 {
                return Packet(kind: kind, payload: body)
            }
        }
    }
}

enum CameraAddress {
    static func valid(_ string: String) -> Bool {
        let parts = string.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { UInt8($0) }
        guard numbers.count == 4, parts.count == 4, numbers.map({ String($0) }).joined(separator: ".") == string,
              numbers[3] != 255 else { return false }
        return numbers[0] == 10 || (numbers[0] == 192 && numbers[1] == 168)
            || (numbers[0] == 172 && (16...31).contains(numbers[1]))
            || (numbers[0] == 169 && numbers[1] == 254)
    }
}
