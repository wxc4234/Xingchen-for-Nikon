import Foundation
import CryptoKit

enum TransferFormat: String, CaseIterable {
    case raw = "仅 RAW", all = "全部", rendered = "JPEG / HEIF", movies = "视频"
    var autoTitle: String { self == .all ? "全部照片" : rawValue }

    // 浏览时“全部”可列出视频。自动接收沿用既有照片范围，视频须主动选择。
    func receives(_ file: CameraFile, demo: Bool) -> Bool {
        if file.movie || self == .movies { return file.movie && self == .movies }
        return demo || includes(file)
    }

    func includes(_ file: CameraFile) -> Bool {
        switch self {
        case .all: true
        case .movies: file.movie
        case .raw: file.raw
        case .rendered: ["JPEG", "JPG", "HEIF", "HEIC", "HIF"].contains(file.ext)
        }
    }
}

struct Job: Identifiable {
    enum State: Equatable {
        case queued, downloading, paused, failed(String), saved, duplicate
        var finished: Bool { self == .saved || self == .duplicate }
        var text: String {
            switch self {
            case .queued: "等待中"
            case .downloading: "正在传输"
            case .paused: "已暂停"
            case .failed(let reason): reason
            case .saved: "已存入图库"
            case .duplicate: "图库已有"
            }
        }
    }
    var id: String { file.key }
    let file: CameraFile
    var bytes = 0
    var state = State.queued
    var progress: Double { min(1, Double(bytes) / Double(file.size)) }
}

extension CameraFile {
    var confirmedBytes: Int {
        let url = partial
        let checkpoint = url.appendingPathExtension("offset")
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if !FileManager.default.fileExists(atPath: checkpoint.path) { return size }
        let valid = (try? String(contentsOf: checkpoint, encoding: .utf8)).flatMap(Int.init) ?? 0
        return (0...size).contains(valid) ? valid : 0
    }

    var partial: URL {
        let token = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        // ImageIO 会用最后一个扩展名确定 RAW 解码器。保留机身格式，同时避免用外部文件名拼路径。
        return Paths.cache.appending(path: token + ".part." + ext.lowercased())
    }
}

// 以较小的请求试探机身。只在机身完整响应且足够快时扩大，给较慢的 Wi-Fi 留出暂停点。
struct TransferWindow {
    static let mib = 1024 * 1024
    private(set) var bytes = 2 * mib
    private var ceiling = 8 * mib

    mutating func received(_ count: Int, in elapsed: Duration) {
        if elapsed > .milliseconds(1400) { bytes = max(Self.mib, bytes / 2) }
        else if count == bytes && elapsed < .milliseconds(480) { bytes = min(ceiling, bytes * 2) }
    }

    mutating func reduce() -> Bool {
        guard bytes > Self.mib else { return false }
        ceiling = max(Self.mib, min(2 * Self.mib, bytes / 2))
        bytes = ceiling
        return true
    }
}

extension CameraSession {
    // 事务失败只保留已确认部分。DeviceBusy 可以安全重读，绝不在损坏的 TCP 流上重发。
    private func receive(_ code: UInt16, _ args: [UInt32], limit: Int, to target: Packet.Destination) async throws -> Int {
        let delays = [120, 300, 700]
        var retries = 0
        while true {
            do {
                _ = try await call(code, args, limit: limit, target: target)
                let count = Int(try target.file.offset()) - target.offset
                guard count <= limit else { throw CameraFault.invalid }
                return count
            } catch {
                try target.file.truncate(atOffset: UInt64(target.offset))
                try target.file.seek(toOffset: UInt64(target.offset))
                await target.report(target.offset)
                guard error as? CameraFault == .response(0x2019), retries < delays.count else { throw error }
                try await Task.sleep(for: .milliseconds(delays[retries]))
                retries += 1
            }
        }
    }

    func download(_ entry: CameraFile, activity: @escaping @Sendable (Int) async -> Void = { _ in },
                  progress: @escaping @Sendable (Int) async -> Void) async throws -> URL {
        let total = Int(entry.size)
        if entry.movie {
            guard total>0, entry.size != .max else { throw Note("相机未提供准确的视频长度，请使用 USB 或读卡器。") }
        } else if total<=0 || total>Self.maxPhoto { throw CameraFault.oversized }
        // 换卡、重连后句柄可复用，先核对机身、存储卡、句柄、文件名、长度和拍摄时间。
        guard try await file(entry.id)?.key == entry.key else { throw Note("相机文件已变化，请重新选片。") }
        let url = entry.partial
        let fm = FileManager.default
        // 预览 JPEG 或回退读取完整原片时已拿到全部字节，确认当前机身文件未换后直接入库。
        if !entry.dateString.isEmpty, let saved = cardCache.images.object(forKey: entry.key as NSString),
           saved.kind == .original, saved.bytes.count == total {
            try Task.checkCancellation()
            try saved.bytes.write(to: url, options: .atomic)
            try? fm.removeItem(at: url.appendingPathExtension("offset"))
            await progress(total)
            return url
        }
        if !fm.fileExists(atPath: url.path) {
            guard fm.createFile(atPath: url.path, contents: nil) else { throw Note("未能创建缓存，请检查剩余空间。") }
        }
        let file = try FileHandle(forUpdating: url)
        defer { try? file.close() }
        // 程序被系统结束时，最后一笔可能还未收到 OK。恢复时先丢弃这一笔，之后再比较尾部。
        let checkpoint = url.appendingPathExtension("offset")
        var offset = entry.confirmedBytes
        func whole() async throws -> URL {
            guard total<=Self.maxPhoto else { throw Note("机身不支持大文件分段，请使用 USB 或读卡器。") }
            try Data("0".utf8).write(to: checkpoint, options: .atomic)
            try file.truncate(atOffset: 0)
            try file.seek(toOffset: 0)
            await progress(0)
            let target = Packet.Destination(file: file, offset: 0, report: activity)
            guard try await receive(0x1009, [entry.id], limit: total, to: target) == total else { throw CameraFault.invalid }
            try? fm.removeItem(at: checkpoint)
            await progress(total)
            return url
        }
        guard info?.operations.contains(0x101B) == true else { return try await whole() }
        if offset > total || entry.dateString.isEmpty { offset = 0 }
        if offset > 0 {
            let check = min(16384, offset)
            try file.seek(toOffset: UInt64(offset - check))
            let last = try file.read(upToCount: check)
            do {
                let current = try await readData(0x101B, [entry.id, UInt32(offset - check), UInt32(check)], limit: check)
                if last != current { offset = 0 }
            } catch CameraFault.response(let code) where code == 0x2005 || code == 0x201D {
                return try await whole()
            }
        }
        try file.truncate(atOffset: UInt64(offset))
        try file.seek(toOffset: UInt64(offset))
        await progress(offset)
        var window = TransferWindow()
        while offset < total {
            try Task.checkCancellation()
            let chunk = min(window.bytes, total - offset)
            let target = Packet.Destination(file: file, offset: offset, report: activity)
            try Data(String(offset).utf8).write(to: checkpoint, options: .atomic)
            let started = ContinuousClock.now
            let count: Int
            do {
                count = try await receive(0x101B, [entry.id, UInt32(offset), UInt32(chunk)], limit: chunk, to: target)
            } catch CameraFault.response(0x201D) {
                if window.reduce() { continue }
                return try await whole()
            } catch CameraFault.response(0x2005) {
                return try await whole()
            }
            if count == 0 {
                if window.reduce() { continue }
                return try await whole()
            }
            window.received(count, in: ContinuousClock.now - started)
            offset += count
            try? fm.removeItem(at: checkpoint)
            await progress(offset)
        }
        try? fm.removeItem(at: checkpoint)
        return url
    }
}
