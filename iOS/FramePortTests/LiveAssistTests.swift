import XCTest
import UIKit
@testable import FramePort

final class LiveAssistTests: XCTestCase {
    func testCoordinatesAndBrokenMetadata() throws {
        var header = Data()
        for n:UInt16 in [960,640,6000,4000,3000,2000,3600,2000] { header.put(n.bigEndian) }
        let size = CGSize(width:960,height:640)
        for prefix in [Data(),Data(count:12)] {
            let area = try XCTUnwrap(LiveArea.read(prefix+header,jpeg:size))
            XCTAssertEqual(area.parameters(.zero),[2100,1000])
            XCTAssertEqual(area.parameters(CGPoint(x:0.5,y:0.5)),[3600,2000])
            XCTAssertEqual(area.parameters(CGPoint(x:1,y:1)),[5099,2999])
            XCTAssertNil(area.parameters(CGPoint(x:-0.1,y:0.2)))
        }
        XCTAssertNil(LiveArea.read(header,jpeg:CGSize(width:960,height:540)))
        XCTAssertNil(LiveArea.read(header.prefix(15),jpeg:size))
        header[12] = 0xff
        XCTAssertNil(LiveArea.read(header,jpeg:size))
        XCTAssertThrowsError(try LivePacket(Data([0xff,0xd8,0xff])))
    }

    func testPostviewDoesNotFallBackToAnOlderExposure() throws {
        func file(_ id: UInt32, _ name: String, size: UInt32 = 900) throws -> CameraFile {
            var bytes = Data()
            bytes.put(UInt32(1))
            bytes.put(UInt16(0x3801))
            bytes.put(UInt16(0))
            bytes.put(size)
            bytes.append(Data(count:40))
            for text in [name,"20261230T090930"] {
                bytes.put(UInt8(text.utf16.count+1))
                for code in text.utf16 { bytes.put(code) }
                bytes.put(UInt16(0))
            }
            return try XCTUnwrap(CameraFile(id:id,data:bytes,device:"Nikon",includePending:true))
        }
        let first = try file(2,"A.JPG")
        let newest = try file(4,"B.NEF")
        let movie = try file(9,"OTHER.MOV")
        XCTAssertEqual(CameraFile.reviewCandidates([first,newest,movie]).map(\.id),[4])
        let jpeg = try file(3,"b.jpg")
        XCTAssertEqual(CameraFile.reviewCandidates([first,newest,jpeg]).map(\.id),[3,4])
        for length: UInt32 in [0,.max] {
            let pending = try file(10,"C.NEF",size:length)
            XCTAssertTrue(CameraFile.reviewCandidates([first,jpeg,movie,pending]).isEmpty)
        }
    }

    func testTapAndOnlyNewHandles() async throws {
        let camera = CameraSession(command:DemoWire(),event:DemoWire())
        let info = try await camera.begin(guid:UUID(),disconnected:{})
        XCTAssertTrue(info.operations.contains(0x9205))
        _ = try await camera.call(0x9201)
        let packet = try await camera.viewfinder()
        let size = try XCTUnwrap(UIImage(data:packet.jpeg)?.size)
        let area = try XCTUnwrap(LiveArea.read(packet.header,jpeg:size))
        let focused = try await camera.moveFocus(CGPoint(x:0.7,y:0.52),area:area)
        XCTAssertTrue(focused)
        let before = try await Set(camera.handles())
        let empty = try await camera.latestPhoto(since:before)
        XCTAssertNil(empty)
        try await camera.shutter()
        let review = try await camera.latestPhoto(since:before)
        XCTAssertEqual(review?.photo.name,"DEMO_0004.JPG")
        let unchanged = try await camera.handles()
        XCTAssertEqual(unchanged.count,before.count+1)
        _ = try await camera.call(0x9202)
        await camera.end()
    }
}
