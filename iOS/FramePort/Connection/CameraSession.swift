import Foundation
import UIKit
import ImageIO

actor CameraSession {
    private let command: any PTPWire
    private let event: any PTPWire
    private var transaction: UInt32 = 0
    private var open = false
    private var running = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var events: Task<Void, Never>?
    private var stopped = false
    private(set) var info: CameraInfo?
    let cardCache = CardPictureCache()
    static let maxPhoto = 160 * 1024 * 1024

    init(command: any PTPWire, event: any PTPWire) {
        self.command = command
        self.event = event
    }

    init(host: String) {
        command = CameraTCP(host: host)
        event = CameraTCP(host: host)
    }

    nonisolated func abort() { command.stop(); event.stop() }

    func begin(guid: UUID, objectAdded: @escaping @Sendable (UInt32) async -> Void = { _ in },
               disconnected: @escaping @Sendable () async -> Void) async throws -> CameraInfo {
        (command as? CameraTCP)?.start()
        var uuid = guid.uuid
        var identity = withUnsafeBytes(of: &uuid) { Data($0) }
        for unit in (Brand.name + "\0").utf16 { identity.put(unit) }
        identity.put(UInt32(0x10000))
        try await command.send(.frame(1, identity))
        let reply = try await Packet.next(command)
        guard reply.kind == 2 else { throw CameraFault.refused }
        var ack = Reader(reply.payload)
        let sessionID = try ack.take(4)
        let responder = ack.left >= 16 ? try ack.take(16) : Data()
        (event as? CameraTCP)?.start()
        try await event.send(.frame(3, sessionID))
        guard try await Packet.next(event).kind == 4 else { throw CameraFault.refused }
        let eventWire = event
        events = Task { [weak self] in
            do {
                while !Task.isCancelled {
                    let packet = try await Packet.next(eventWire, wait: true, max: 65536)
                    guard packet.kind == 8 else { throw CameraFault.invalid }
                    if packet.payload.count >= 10 {
                        var event = Reader(packet.payload)
                        let code = try event.number(UInt16.self)
                        _ = try event.number(UInt32.self)
                        if code == 0x4002 { await objectAdded(try event.number(UInt32.self)) }
                    }
                }
            } catch {
                if !Task.isCancelled {
                    self?.abort()
                    await disconnected()
                }
            }
        }
        var camera = try await CameraInfo(call(0x1001))
        if Set(responder).count > 1 { camera.responderID = responder.base64EncodedString() }
        _ = try await call(0x1002, [1])
        open = true
        if camera.operations.contains(0x90CA) {
            do {
                var properties = Reader(try await call(0x90CA))
                camera.properties.formUnion(try properties.array(UInt16.self))
            } catch CameraFault.response { /* 固件可能只在特定模式下返回扩展属性。 */ }
        }
        info = camera
        return camera
    }

    func end() async {
        events?.cancel()
        if open { _ = try? await call(0x1003) }
        stopped = true
        open = false
        abort()
    }

    private func acquire() async {
        if !running { running = true; return }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func release() {
        if waiting.isEmpty { running = false }
        else { waiting.removeFirst().resume() }
    }

    // actor 在 await 处可重入。整个“命令 → 数据 → 响应”只允许一位使用者，取消也要读完当前事务。
    func call(_ op: UInt16, _ args: [UInt32] = [], output: Data? = nil, limit: Int = 8_388_608,
              target: Packet.Destination? = nil) async throws -> Data {
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        guard !stopped else { throw CameraFault.lost }
        if let info, !info.operations.contains(op), op != 0x1003 { throw CameraFault.unsupported }
        let id: UInt32
        if open { transaction &+= 1; id = transaction }
        else { id = 0 }
        do {
            var request = Data()
            request.put(UInt32(output == nil ? 1 : 2))
            request.put(op)
            request.put(id)
            for arg in args { request.put(arg) }
            try await command.send(.frame(6, request))
            if let output {
                var start = Data()
                start.put(id)
                start.put(UInt64(output.count))
                var end = Data()
                end.put(id)
                end.append(output)
                try await command.send(.frame(9, start))
                try await command.send(.frame(12, end))
            }
            var result = Data()
            var size: UInt64?
            var ended = false
            var received = 0
            while true {
                let packet = try await Packet.next(command, max: max(limit + 4, 128),
                                                   target: size != nil && !ended ? target : nil,
                                                   transaction: id, received: received)
                var body = Reader(packet.payload)
                if packet.kind == 7 {
                    let status = try body.number(UInt16.self)
                    guard try body.number(UInt32.self) == id else { throw CameraFault.invalid }
                    guard status == 0x2001 else { throw CameraFault.response(status) }
                    if let size {
                        guard ended, size == .max || size == UInt64(received) else { throw CameraFault.invalid }
                    }
                    return result
                }
                guard try body.number(UInt32.self) == id, !ended else { throw CameraFault.invalid }
                switch packet.kind {
                case 9:
                    guard size == nil else { throw CameraFault.invalid }
                    let total = try body.number(UInt64.self)
                    guard total <= UInt64(limit) || total == .max else { throw CameraFault.oversized }
                    size = total
                    if target == nil, total != .max { result.reserveCapacity(min(Int(total), 8 * 1024 * 1024)) }
                case 10, 12:
                    received += body.left + packet.streamed
                    guard size != nil, received <= limit else { throw CameraFault.invalid }
                    if target == nil { result.append(contentsOf: packet.payload.dropFirst(4)) }
                    ended = packet.kind == 12
                default: throw CameraFault.invalid
                }
            }
        } catch CameraFault.response(let code) {
            throw CameraFault.response(code)
        } catch {
            stopped = true
            abort()
            throw error
        }
    }

    // 只对明确回复 DeviceBusy 的只读操作退避。超时、快门、对焦和写入都不重发。
    func readData(_ op: UInt16, _ args: [UInt32] = [], limit: Int = 8_388_608) async throws -> Data {
        guard [0x1004, 0x1007, 0x1008, 0x1009, 0x100A, 0x90C4, 0x1014, 0x101B].contains(op)
        else { throw CameraFault.unsupported }
        for delay in [120, 300, 700] {
            do { return try await call(op, args, limit: limit) }
            catch CameraFault.response(0x2019) { try await Task.sleep(for: .milliseconds(delay)) }
        }
        return try await call(op, args, limit: limit)
    }

    func checkLink() async throws {
        if info?.operations.contains(0x1004) == true {
            _ = try await call(0x1004, limit: 4096)
        }
    }

    func handles() async throws -> [UInt32] {
        var list = Reader(try await readData(0x1004))
        let stores = try list.array(UInt32.self).filter { $0 != 0 && $0 != .max }
        guard stores.count <= 64 else { throw CameraFault.invalid }
        var ids = [UInt32]()
        for storage in stores {
            var objects = Reader(try await readData(0x1007, [storage, 0, 0]))
            ids.append(contentsOf: try objects.array(UInt32.self))
        }
        return Array(Set(ids)).sorted(by: >)
    }

    func file(_ id: UInt32) async throws -> CameraFile? {
        guard let info else { throw CameraFault.lost }
        return try await CameraFile(id: id, data: readData(0x1008, [id]), device: info.model + info.identity)
    }

    func thumbnail(_ id: UInt32) async throws -> Data {
        func reduced(_ bytes: Data) -> Data {
            guard bytes.count > 128 * 1024 else { return bytes }
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceThumbnailMaxPixelSize: 512]
            guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return Data() }
            return UIImage(cgImage: image).jpegData(compressionQuality: 0.84) ?? Data()
        }
        if info?.operations.contains(0x100A) == true {
            do { return try await reduced(call(0x100A, [id], limit: 4_194_304)) }
            catch CameraFault.response { }
        }
        return try await reduced(call(0x90C4, [id], limit: 6_291_456))
    }

    func setting(_ id: UInt16) async throws -> CameraSetting {
        guard info?.properties.contains(id) == true, CameraSetting.labels[id] != nil else { throw CameraFault.unsupported }
        return try await CameraSetting(id: id, data: readData(0x1014, [UInt32(id)]))
    }

    func set(_ id: UInt16, value: Int64) async throws -> CameraSetting {
        let before = try await setting(id)
        let data = try before.encoded(value)
        _ = try await call(0x1016, [UInt32(id)], output: data)
        let after = try await setting(id)
        guard after.current == value else { throw Note("机身未采用所选值，已重新读取当前参数。") }
        return after
    }

    func shutter() async throws {
        if info?.operations.contains(0x9207) == true {
            _ = try await call(0x9207, [0xfffffffe, 0])
        } else {
            _ = try await call(0x100E, [0, 0])
        }
    }

    func liveFrame() async throws -> Data {
        let data = try await call(0x9203)
        guard let start = data.range(of: Data([0xff, 0xd8, 0xff])),
              let end = data.range(of: Data([0xff, 0xd9]), options: .backwards), start.lowerBound < end.upperBound else {
            throw CameraFault.invalid
        }
        return data.subdata(in: start.lowerBound..<end.upperBound)
    }
}
