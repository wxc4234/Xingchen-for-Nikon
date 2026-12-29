import XCTest
@testable import FramePort

private actor TestWire: PTPWire {
    var input: Data
    private(set) var sent = [Data]()
    init(_ data: Data) { input = data }
    nonisolated func stop() {}
    func send(_ data: Data) { sent.append(data) }
    func read(_ count: Int, waitingForEvent: Bool) throws -> Data {
        guard count <= input.count else { throw CameraFault.lost }
        defer { input.removeFirst(count) }
        return Data(input.prefix(count))
    }
}

final class CameraTests: XCTestCase {
    func testAdaptiveReadAndNoReplayOfCommands() async throws {
        var window = TransferWindow()
        window.received(window.bytes, in: .milliseconds(100))
        XCTAssertEqual(window.bytes, 4 * TransferWindow.mib)
        window.received(window.bytes, in: .seconds(2))
        XCTAssertEqual(window.bytes, 2 * TransferWindow.mib)
        window.received(window.bytes, in: .seconds(2))
        XCTAssertEqual(window.bytes, TransferWindow.mib)
        let busy = Data.frame(7, Data([0x19, 0x20, 0, 0, 0, 0]))
        let ok = Data.frame(7, Data([1, 0x20, 0, 0, 0, 0]))
        let wire = TestWire(busy + ok + busy + ok)
        let camera = CameraSession(command: wire, event: TestWire(Data()))
        _ = try await camera.readData(0x1004)
        do { try await camera.shutter(); XCTFail("应保留机身忙回复") }
        catch { XCTAssertEqual(error as? CameraFault, .response(0x2019)) }
        for op: UInt16 in [0x100E, 0x9207, 0x1016, 0x90C1] {
            do { _ = try await camera.readData(op); XCTFail("禁止重试写入或快门") }
            catch { XCTAssertEqual(error as? CameraFault, .unsupported) }
        }
        let sent = await wire.sent
        XCTAssertEqual(sent.count, 3)
    }

    func testSessionAndTransfer() async throws {
        let camera = CameraSession(command: DemoWire(), event: DemoWire())
        let info = try await camera.begin(guid: UUID(), disconnected: {})
        XCTAssertTrue(info.live)
        XCTAssertTrue(info.canShoot)
        let ids = try await camera.handles()
        XCTAssertEqual(ids, [3, 2, 1])
        let result = try await camera.file(3)
        let entry = try XCTUnwrap(result)
        XCTAssertEqual(entry.name, "DEMO_0003.JPG")
        XCTAssertFalse(TransferFormat.raw.includes(entry))
        XCTAssertTrue(TransferFormat.rendered.includes(entry))
        let thumb = try await camera.thumbnail(3)
        XCTAssertNotNil(UIImage(data: thumb))
        let source = try Data(contentsOf: XCTUnwrap(Demo.Night.url))
        try FileManager.default.createDirectory(at: Paths.cache, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: entry.partial) }
        try source.prefix(65536).write(to: entry.partial)
        let target = try await camera.download(entry) { _ in }
        XCTAssertEqual(try Data(contentsOf: target), source)
        try Data(repeating: 0, count: 65536).write(to: entry.partial)
        let retried = try await camera.download(entry) { _ in }
        XCTAssertEqual(try Data(contentsOf: retried), source)
        let before = try await camera.setting(0x5010)
        XCTAssertTrue(before.writable)
        XCTAssertEqual(before.current, 0)
        let after = try await camera.set(0x5010, value: -667)
        XCTAssertEqual(after.current, -667)
        XCTAssertEqual(try after.encoded(-667), Data([0x65, 0xfd]))
        XCTAssertThrowsError(try after.encoded(55))
        let battery = try await camera.setting(0x5001)
        XCTAssertThrowsError(try battery.encoded(20))
        _ = try await camera.call(0x9201)
        let live = try await camera.liveFrame()
        XCTAssertNotNil(UIImage(data: live))
        try await camera.shutter()
        _ = try await camera.call(0x9202)
        let updated = try await camera.handles()
        XCTAssertEqual(updated.count, 4)
        await camera.end()
    }

    func testConcurrencyAndUnsupportedOperation() async throws {
        let session = CameraSession(command: DemoWire(), event: DemoWire())
        _ = try await session.begin(guid: UUID(), disconnected: {})
        try await withThrowingTaskGroup(of: Void.self) { group in
            for code: UInt16 in [0x5005, 0x5007, 0x500D, 0x500F, 0x5010, 0x5001] {
                group.addTask {
                    let descriptor = try await session.setting(code)
                    XCTAssertEqual(descriptor.id, code)
                }
            }
            try await group.waitForAll()
        }
        do { _ = try await session.call(0xFFFF); XCTFail() }
        catch { XCTAssertEqual(error as? CameraFault, .unsupported) }
        await session.end()
    }

    func testRejectTruncationAndUnknownAddresses() {
        var short = Reader(Data([2, 0x41]))
        XCTAssertThrowsError(try short.string())
        var large = Reader(Data(repeating: 0xff, count: 4))
        XCTAssertThrowsError(try large.array(UInt32.self))
        XCTAssertThrowsError(try CameraInfo(Data()))
        XCTAssertThrowsError(try CameraFile(id: 1, data: Data(repeating: 0, count: 19), device: "test"))
        for address in ["example.org", "8.8.8.8", "192.168.001.1", "192.168.1.999", "192.168.1.1:15740", "172.34.1.1"] {
            XCTAssertFalse(CameraAddress.valid(address))
        }
        for address in ["192.168.1.1", "172.16.0.2", "10.0.0.2", "169.254.100.1"] { XCTAssertTrue(CameraAddress.valid(address)) }
    }

    func testMalformedLengthAndWrongTransaction() async throws {
        for input in [Data([7, 0, 0, 0, 1, 0, 0, 0]), Data(repeating: 255, count: 8),
                      Data.frame(7, Data([1, 32, 44, 0, 0, 0])),
                      Data.frame(9, Data([0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0])) + Data.frame(12, Data([0, 0, 0, 0, 1])) + Data.frame(7, Data([1, 32, 0, 0, 0, 0]))] {
            let camera = CameraSession(command: TestWire(input), event: TestWire(Data()))
            do { _ = try await camera.call(0x1001); XCTFail() }
            catch { XCTAssertEqual(error as? CameraFault, .invalid) }
        }
    }

    func testBusyReplyAndPing() async throws {
        let wire = TestWire(Data.frame(13) + Data.frame(7, Data([0x19, 0x20, 0, 0, 0, 0])))
        let camera = CameraSession(command: wire, event: TestWire(Data()))
        do { _ = try await camera.call(0x1001); XCTFail() }
        catch { XCTAssertEqual(error as? CameraFault, .response(0x2019)) }
        let sent = await wire.sent
        XCTAssertEqual(sent.last, Data.frame(14))
    }
}
