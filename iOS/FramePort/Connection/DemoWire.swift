import Foundation
import CoreImage

// 演示只替换字节流。上层的握手、机身能力判断、参数回读、文件传输都走正式代码。
actor DemoWire: PTPWire {
    private var inbox = Data()
    private var stopped = false
    private var pending: (id: UInt32, prop: UInt16)?
    private var album = [Data]()
    private var live = false
    private var values: [UInt16: UInt16] = [0x5001: 86, 0x5007: 400, 0x500D: 80, 0x500F: 400, 0x5010: 0, 0x5005: 2]
    private let options: [UInt16: [UInt16]] = [
        0x5001: [], 0x5007: [350, 400, 450, 500, 560, 630, 710, 800, 1100, 1600],
        0x500D: [10, 20, 40, 80, 167, 333, 667, 1250, 2500, 5000, 10000],
        0x500F: [100, 200, 400, 800, 1600, 3200, 6400], 0x5005: [2, 4, 5, 6, 7],
        0x5010: [-2000, -1000, -667, -333, 0, 333, 667, 1000, 2000].map { UInt16(bitPattern: Int16($0)) }
    ]
    private var cachedFrame: Data?
    private let context = CIContext(options: [.cacheIntermediates: false])

    private var gridBytes = [Int: Data]()
    private var rawSample = false

    init() {
        let samples = [Demo.Summit, .Coast, .Night].compactMap { sample in sample.url.flatMap { try? Data(contentsOf: $0) } }
        album = samples
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["FRAMEPORT_TEST_MANY"] == "1", !samples.isEmpty {
            album = (0..<81).map { samples[$0 % samples.count] }
        }
        if ProcessInfo.processInfo.environment["FRAMEPORT_TEST_CAMERA_NEF"] == "1",
           let nef = try? Data(contentsOf: URL.documentsDirectory.appending(path: "FramePortFixtures/DSC_0060_DX_Lossless.NEF"), options: .mappedIfSafe) {
            album = [nef]
            rawSample = true
        }
        #endif
    }

    nonisolated func stop() { Task { await self.close() } }
    private func close() { stopped = true }

    func read(_ count: Int, waitingForEvent: Bool) async throws -> Data {
        if waitingForEvent && inbox.isEmpty {
            while !stopped { try await Task.sleep(for: .milliseconds(500)) }
        }
        guard !stopped, inbox.count >= count else { throw CameraFault.lost }
        defer { inbox.removeFirst(count) }
        return Data(inbox.prefix(count))
    }

    private func reply(_ id: UInt32, _ payload: Data? = nil, status: UInt16 = 0x2001) {
        if let payload {
            var size = Data()
            size.put(id)
            size.put(UInt64(payload.count))
            inbox.append(.frame(9, size))
            var data = Data()
            data.put(id)
            data.append(payload)
            inbox.append(.frame(12, data))
        }
        var result = Data()
        result.put(status)
        result.put(id)
        inbox.append(.frame(7, result))
    }

    private func render(_ data: Data, edge: CGFloat, exposure: Bool) throws -> Data {
        guard var image = CIImage(data: data) else { throw CameraFault.invalid }
        let scale = edge / max(image.extent.width, image.extent.height)
        image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        if exposure {
            let bias = Double(Int16(bitPattern: values[0x5010] ?? 0)) / 1000
            let iso = Double(values[0x500F] ?? 400) / 400
            let aperture = Double(values[0x5007] ?? 400) / 400
            let speed = Double(values[0x500D] ?? 80) / 80
            let ev = max(-4, min(4, bias + log2(iso * speed / (aperture * aperture))))
            image = image.applyingFilter("CIExposureAdjust", parameters: ["inputEV": ev])
            let temp: CGFloat = [2: 6500, 4: 5800, 5: 4700, 6: 3500, 7: 7100][values[0x5005] ?? 2] ?? 6500
            image = image.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: temp, y: 0), "inputTargetNeutral": CIVector(x: 6500, y: 0)
            ])
        }
        guard let bytes = context.jpegRepresentation(of: image, colorSpace: CGColorSpaceCreateDeviceRGB()) else { throw CameraFault.invalid }
        return bytes
    }

    func send(_ data: Data) async throws {
        var r = Reader(data)
        _ = try r.number(UInt32.self)
        let type = try r.number(UInt32.self)
        switch type {
        case 1:
            var hello = Data()
            hello.put(UInt32(12))
            inbox.append(.frame(2, hello))
        case 3: inbox.append(.frame(4))
        case 9: break
        case 12:
            guard let request = pending, try r.number(UInt32.self) == request.id else { throw CameraFault.invalid }
            let value = try r.number(UInt16.self)
            guard options[request.prop]?.contains(value) == true else { reply(request.id, status: 0x201C); return }
            values[request.prop] = value
            cachedFrame = nil
            pending = nil
            reply(request.id)
        case 6:
            _ = try r.number(UInt32.self)
            let op = try r.number(UInt16.self)
            let id = try r.number(UInt32.self)
            let key = r.left >= 4 ? try r.number(UInt32.self) : 0
            var bytes = Data()
            switch op {
            case 0x1001:
                bytes.put(UInt16(100))
                bytes.put(UInt32(10))
                bytes.put(UInt16(100))
                bytes.ptp("Nikon")
                bytes.put(UInt16(0))
                bytes.list([0x1001, 0x1002, 0x1003, 0x1004, 0x1007, 0x1008, 0x100A, 0x1009, 0x101B,
                            0x1014, 0x1016, 0x9201, 0x9202, 0x9203, 0x9205, 0x9207, 0x90C1] as [UInt16])
                bytes.put(UInt32(0))
                bytes.list(values.keys.sorted())
                bytes.put(UInt64(0))
                for str in ["Nikon", "Z50II · 演示", "1.0", "DEMO"] { bytes.ptp(str) }
            case 0x1002, 0x1003, 0x90C1: reply(id); return
            case 0x1004: bytes.list([UInt32(1)])
            case 0x1007: bytes.list(album.indices.map { UInt32($0 + 1) })
            case 0x1008, 0x100A, 0x1009, 0x101B:
                guard key > 0, Int(key) <= album.count else { reply(id, status: 0x2009); return }
                let file = album[Int(key) - 1]
                if op == 0x1008 {
                    bytes.put(UInt32(1))
                    bytes.put(UInt16(0x3801))
                    bytes.put(UInt16(0))
                    bytes.put(UInt32(file.count))
                    bytes.append(Data(count: 40))
                    bytes.ptp(rawSample ? "DEMO_0060.NEF" : String(format: "DEMO_%04d.JPG", key))
                    bytes.ptp("20261201T120000")
                } else if op == 0x100A {
                    if rawSample, let range = NEFIndex(file, size: file.count)?.pictures.first { bytes = file.subdata(in: range) }
                    else if let hit = gridBytes[file.count] { bytes = hit }
                    else {
                        bytes = try render(file, edge: 512, exposure: false)
                        if gridBytes.count < 3 { gridBytes[file.count] = bytes }
                    }
                } else if op == 0x101B {
                    let offset = Int(try r.number(UInt32.self)), length = Int(try r.number(UInt32.self))
                    guard offset <= file.count else { reply(id, status: 0x201D); return }
                    bytes = file.subdata(in: offset..<min(file.count, offset + length))
                } else { bytes = file }
            case 0x1014:
                let prop = UInt16(truncatingIfNeeded: key)
                guard let value = values[prop], let options = options[prop] else { reply(id, status: 0x200A); return }
                bytes.put(prop)
                bytes.put(UInt16(prop == 0x5010 ? 3 : 4))
                bytes.put(UInt8(options.isEmpty ? 0 : 1))
                bytes.put(value)
                bytes.put(value)
                bytes.put(UInt8(2))
                bytes.put(UInt16(options.count))
                for option in options { bytes.put(option) }
            case 0x1016: pending = (id, UInt16(truncatingIfNeeded: key)); return
            case 0x9201, 0x9202: live = op == 0x9201; reply(id); return
            case 0x9203:
                guard live, album.count >= 3 else { reply(id, status: 0x2019); return }
                if cachedFrame == nil { cachedFrame = try render(album[album.count % 3], edge: 960, exposure: true) }
                if let frame = cachedFrame, let image = CIImage(data:frame) {
                    let w = UInt16(image.extent.width), h = UInt16(image.extent.height)
                    for n in [w,h,w*4,h*4,w*4,h*4,w*2,h*2] { bytes.put(n.bigEndian) }
                    bytes.append(frame)
                }
            case 0x9205:
                guard live, r.left == 4, key < 3840, try r.number(UInt32.self)<3840 else {
                    reply(id,status:0x201D); return
                }
                reply(id)
                return
            case 0x9207:
                guard album.count >= 3, album.count < 100 else { reply(id, status: 0x200C); return }
                album.append(try render(album[album.count % 3], edge: 1380, exposure: true))
                cachedFrame = nil
                reply(id)
                return
            default: reply(id, status: 0x2005); return
            }
            reply(id, bytes)
        default: throw CameraFault.invalid
        }
    }
}

private extension Data {
    mutating func ptp(_ string: String) {
        put(UInt8(string.utf16.count + 1))
        for word in string.utf16 { put(word) }
        put(UInt16(0))
    }

    mutating func list<T: FixedWidthInteger>(_ values: [T]) {
        put(UInt32(values.count))
        for value in values { put(value) }
    }
}
