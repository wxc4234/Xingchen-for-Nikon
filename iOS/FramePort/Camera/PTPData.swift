import Foundation

enum CameraFault: LocalizedError, Equatable {
    case timeout, lost, localPermission, invalid, oversized, refused, unsupported, response(UInt16)

    var errorDescription: String? {
        switch self {
        case .timeout: "相机没有响应。请确认手机已加入相机 Wi‑Fi，允许了本地网络访问，且相机没有休眠。"
        case .localPermission: "iPhone 未允许本地网络访问。请在星辰的系统设置里打开「本地网络」，再点连接。"
        case .lost: "相机连接已断开。请检查 Wi‑Fi，再点重新连接。"
        case .invalid: "相机回复不完整，已停止本次操作。"
        case .oversized: "文件超过本应用的照片传输上限。请改用读卡器。"
        case .refused: "相机拒绝会话。请关闭其他相机应用，核对机身连接模式和配对提示。"
        case .unsupported: "当前相机或拍摄模式不支持这个操作。"
        case .response(0x2019): "相机正在忙，请稍后再试。"
        case .response(0x200F): "机身拒绝操作，请检查当前拍摄模式。"
        case .response(0x2009): "照片已变化，请刷新相机相册。"
        case .response(0x2005), .response(0x200A): "相机没有开放这项功能。"
        case .response(let code): String(format: "机身返回 0x%04X，请检查相机屏幕。", code)
        }
    }
}

extension Data {
    mutating func put<T: FixedWidthInteger>(_ number: T) {
        var value = number.littleEndian
        Swift.withUnsafeBytes(of: &value) { append(contentsOf: $0) }
    }

    static func frame(_ type: UInt32, _ payload: Data = Data()) -> Data {
        var data = Data()
        data.put(UInt32(payload.count + 8))
        data.put(type)
        data.append(payload)
        return data
    }
}

// 网络中的字符串、集合长度和数据类型均来自机身，按剩余字节及数量双重限制。
struct Reader {
    let data: Data
    var index = 0
    init(_ data: Data) { self.data = data }
    var left: Int { data.count - index }

    mutating func take(_ n: Int) throws -> Data {
        guard n >= 0, n <= left else { throw CameraFault.invalid }
        defer { index += n }
        return data.subdata(in: (data.startIndex + index)..<(data.startIndex + index + n))
    }

    mutating func number<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
        guard left >= MemoryLayout<T>.size else { throw CameraFault.invalid }
        defer { index += MemoryLayout<T>.size }
        return data.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: index, as: T.self)) }
    }

    mutating func string() throws -> String {
        let length = Int(try number(UInt8.self))
        if length == 0 { return "" }
        let bytes = try take(length * 2)
        guard let string = String(data: bytes, encoding: .utf16LittleEndian) else { throw CameraFault.invalid }
        return string.trimmingCharacters(in: .controlCharacters)
    }

    mutating func array<T: FixedWidthInteger>(_ type: T.Type) throws -> [T] {
        let length = Int(try number(UInt32.self))
        guard length <= 500_000, length <= left / MemoryLayout<T>.size else { throw CameraFault.invalid }
        return try (0..<length).map { _ in try number(type) }
    }

    mutating func scalar(_ type: UInt16) throws -> Int64 {
        switch type {
        case 1: return Int64(try number(Int8.self))
        case 2: return Int64(try number(UInt8.self))
        case 3: return Int64(try number(Int16.self))
        case 4: return Int64(try number(UInt16.self))
        case 5: return Int64(try number(Int32.self))
        case 6: return Int64(try number(UInt32.self))
        default: throw CameraFault.unsupported
        }
    }
}

struct CameraInfo {
    let model: String
    let serial: String
    let version: String
    var responderID = ""
    var identity: String {
        let serial = serial.trimmingCharacters(in: .whitespacesAndNewlines)
        if serial.isEmpty || serial.allSatisfy({ $0 == "0" }) || ["unknown", "n/a"].contains(serial.lowercased()) {
            return responderID
        }
        return serial
    }
    let operations: Set<UInt16>
    var properties: Set<UInt16>

    init(_ bytes: Data) throws {
        var r = Reader(bytes)
        _ = try r.take(8)
        _ = try r.string()
        _ = try r.take(2)
        operations = Set(try r.array(UInt16.self))
        _ = try r.array(UInt16.self)
        properties = Set(try r.array(UInt16.self))
        _ = try r.array(UInt16.self)
        _ = try r.array(UInt16.self)
        let maker = try r.string()
        model = try r.string()
        version = try r.string()
        serial = try r.string()
        guard maker.uppercased().contains("NIKON") || model.uppercased().contains("NIKON"),
              !model.isEmpty else { throw Note("没有识别到尼康相机，请检查 Wi‑Fi。") }
    }

    var live: Bool { operations.isSuperset(of: [0x9201, 0x9202, 0x9203]) }
    var canShoot: Bool { operations.contains(0x9207) || operations.contains(0x100E) }
}

struct CameraFile: Identifiable, Equatable, Codable {
    let id: UInt32
    let name: String
    let size: UInt32
    let dateString: String
    let storage: UInt32
    let key: String
    var thumb: Data?
    var ext: String { (name as NSString).pathExtension.uppercased() }
    var raw: Bool { ["NEF", "NRW", "DNG"].contains(ext) }
    var movie: Bool { Movie.accepts(name) }
    var waitingForSize: Bool { size == 0 || size == .max }
    var date: Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss"
        return formatter.date(from: String(dateString.prefix(15)))
    }

    init?(id: UInt32, data: Data, device: String, includePending: Bool = false) throws {
        var r = Reader(data)
        storage = try r.number(UInt32.self)
        let format = try r.number(UInt16.self)
        _ = try r.take(2)
        size = try r.number(UInt32.self)
        _ = try r.take(40)
        name = (try r.string() as NSString).lastPathComponent
        dateString = r.left > 0 ? try r.string() : ""
        self.id = id
        guard format != 0x3001, size > 0 || includePending,
              Movie.accepts(name) || ["JPG", "JPEG", "HEIC", "HEIF", "HIF", "NEF", "NRW", "DNG", "TIFF", "TIF", "PNG"].contains((name as NSString).pathExtension.uppercased()) else { return nil }
        key = "\(device)|\(storage)|\(id)|\(dateString)|\(size)|\(name)"
    }
}

struct CameraSetting: Identifiable, Equatable {
    static let labels: [UInt16: String] = [0x5001: "电量", 0x5005: "白平衡", 0x5007: "光圈",
        0x500A: "对焦模式", 0x500B: "测光", 0x500D: "快门", 0x500E: "拍摄模式",
        0x500F: "ISO", 0x5010: "曝光补偿", 0xD100: "快门"]
    let id: UInt16
    let type: UInt16
    let current: Int64
    let writable: Bool
    let values: [Int64]
    var label: String { Self.labels[id] ?? "参数" }

    init(id: UInt16, data: Data) throws {
        var r = Reader(data)
        guard try r.number(UInt16.self) == id else { throw CameraFault.invalid }
        self.id = id
        let t = try r.number(UInt16.self)
        type = t
        let settable = try r.number(UInt8.self) == 1
        _ = try r.scalar(t)
        current = try r.scalar(t)
        let form = try r.number(UInt8.self)
        var list = [Int64]()
        if form == 2 {
            let n = Int(try r.number(UInt16.self))
            guard n <= 4096 else { throw CameraFault.invalid }
            for _ in 0..<n { list.append(try r.scalar(t)) }
        } else if form == 1 {
            let start = try r.scalar(t), end = try r.scalar(t), step = try r.scalar(t)
            if start <= end, step > 0, (end - start) / step < 4096 {
                list = Array(stride(from: start, through: end, by: Int(step)))
            }
        }
        var seen = Set<Int64>()
        values = list.filter { seen.insert($0).inserted }
        writable = settable && id != 0x5001 && !values.isEmpty && Self.labels[id] != nil
    }

    func encoded(_ value: Int64) throws -> Data {
        guard writable, values.contains(value) else { throw CameraFault.unsupported }
        var bytes = Data()
        bytes.put(value)
        return bytes.prefix(1 << ((Int(type) - 1) / 2))
    }

    func format(_ value: Int64) -> String {
        switch id {
        case 0x5001: return "\(value)%"
        case 0x5007: return String(format: "ƒ/%g", Double(value) / 100)
        case 0x500D:
            if value == 0xffffffff { return "Bulb" }
            return value <= 0 ? "自动" : value < 10000 ? String(format: "1/%.0f", 10000 / Double(value)) : String(format: "%g s", Double(value) / 10000)
        case 0xD100:
            let a = value >> 16, b = value & 0xffff
            if value == 0xffffffff { return "Bulb" }
            if b != 0 { return b == 1 ? "\(a) s" : "\(a)/\(b)" }
        case 0x500F: return value == 0xffff || value == 0 ? "自动" : "\(value)"
        case 0x5010: return String(format: "%+.1f EV", Double(value) / 1000)
        case 0x5005: return [2: "自动", 3: "一键", 4: "日光", 5: "荧光灯", 6: "白炽灯", 7: "闪光灯", 0x8010: "阴天", 0x8011: "背阴"][value] ?? String(format: "0x%04llX", value)
        case 0x500E: return [1: "M 手动", 2: "P 程序", 3: "A 光圈优先", 4: "S 快门优先"][value] ?? "\(value)"
        case 0x500A: return [1: "手动", 2: "自动", 3: "微距", 0x8010: "AF-S", 0x8011: "AF-C"][value] ?? "\(value)"
        case 0x500B: return [1: "平均", 2: "中央重点", 3: "多区", 4: "点测光"][value] ?? "\(value)"
        default: break
        }
        return "\(value)"
    }
}
