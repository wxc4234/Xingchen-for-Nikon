import XCTest
@testable import FramePort

final class CardImageTests: XCTestCase {
    func testRejectBadOffsetsCountsAndCircularIFDs() {
        XCTAssertNil(NEFIndex(Data([73, 73, 42]), size: 100))
        XCTAssertNil(NEFIndex(Data(repeating: 0xff, count: 70), size: 70))
        var bytes = Data([73, 73, 42, 0, 8, 0, 0, 0])
        bytes.put(UInt16(4))
        for (key, value): (UInt16, UInt32) in [(0x14A, 8), (0x201, 40), (0x202, 5000), (0x112, 6)] {
            bytes.put(key)
            bytes.put(UInt16(4))
            bytes.put(UInt32(1))
            bytes.put(value)
        }
        XCTAssertTrue(NEFIndex(bytes, size: 5039)?.pictures.isEmpty == true)
        let index = NEFIndex(bytes, size: 5040)
        XCTAssertEqual(index?.orientation, 6)
        XCTAssertEqual(index?.pictures, [40..<5040])
        for n in 0..<bytes.count {
            XCTAssertTrue(NEFIndex(Data(bytes.prefix(n)), size: 5040)?.pictures.isEmpty ?? true)
        }
        bytes[6] = 0xff
        XCTAssertTrue(NEFIndex(bytes, size: 5040)?.pictures.isEmpty == true)
    }

    func testJpegDetailRetainsOriginalAndAvoidsDuplicateTransfer() async throws {
        let camera = CameraSession(command: DemoWire(), event: DemoWire())
        defer { camera.abort() }
        _ = try await camera.begin(guid: UUID(), disconnected: {})
        let file = try await camera.file(2)
        let entry = try XCTUnwrap(file)
        let detail = try await camera.picture(entry)
        XCTAssertEqual(detail.kind, .original)
        XCTAssertGreaterThan(max(detail.image.size.width, detail.image.size.height), 1280)
        try FileManager.default.createDirectory(at: Paths.cache, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: entry.partial) }
        let log = ProgressLog()
        let url = try await camera.download(entry) { await log.append($0) }
        let counts = await log.all
        XCTAssertEqual(counts, [Int(entry.size)])
        XCTAssertEqual(try Data(contentsOf: url), try Data(contentsOf: XCTUnwrap(Demo.Coast.url)))
    }

    func testRangeSelectionAndReversal() {
        let ids: [Int] = [23, 21, 18, 16, 6, 4, 2, 1]
        let drag = CardRangeSelection(start: 21, initial: [23, 16])
        XCTAssertEqual(drag.selection(ids: ids, through: 5), [23, 21, 18, 16, 6, 4])
        XCTAssertEqual(drag.selection(ids: ids, through: 2), [23, 21, 18, 16])
        let erase = CardRangeSelection(start: 16, initial: [23, 21, 16, 6, 2])
        XCTAssertEqual(erase.selection(ids: ids, through: 0), [6, 2])
        XCTAssertEqual(erase.selection(ids: ids, through: 5), [23, 21, 2])
        XCTAssertNil(erase.selection(ids: [23], through: 0))
        XCTAssertNil(erase.selection(ids: ids, through: ids.count))
        XCTAssertLessThan(CardRangeSelection<Int>.velocity(y: 20, height: 500), 0)
        XCTAssertGreaterThan(CardRangeSelection<Int>.velocity(y: 495, height: 500), 0)
        XCTAssertEqual(CardRangeSelection<Int>.velocity(y: 300, height: 500), 0)
    }
}
