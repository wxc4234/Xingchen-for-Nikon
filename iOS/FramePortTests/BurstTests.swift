import XCTest
import CoreImage
import UIKit
@testable import FramePort

final class BurstTests: XCTestCase {
    private func photo(_ t: TimeInterval?,_ camera: String="Z") -> Shot {
        Shot(id:UUID(),name:"shot.jpg",ext:"jpg",digest:"",origin:.camera,
             date:t.map { Date(timeIntervalSince1970:$0) },added:Date(),model:camera,
             lens:"",settings:"",width:1024,height:1536,bytes:0)
    }

    func testFriendPicksRequireUniqueFilenames() throws {
        var raw = photo(100), jpeg = photo(100), other = photo(365), beach = photo(141)
        raw.name = "DSC_0210.NEF"
        jpeg.name = "DSC_0210.JPG"
        other.name = "dsc_0210.nef"
        beach.name = "海风 café.jpg"
        raw.recipe.grade.exposure = 0.4
        raw.stars = 4
        let text = try FriendPicks.text(for: [jpeg, beach])
        XCTAssertEqual(text, "DSC_0210.JPG\n海风 café.jpg")
        let list = "\u{FEFF} dsc_0210.JPG \r\nDSC_0210.NEF\n海风 cafe\u{301}.jpg\nDSC_0210.jpg\n\nmissing.jpg\n../DSC_0210.JPG"
        let result = try FriendPicks(list, in: [raw, jpeg, other, beach])
        XCTAssertEqual(result.matches, [jpeg, beach])
        XCTAssertEqual(result.ambiguous, ["DSC_0210.NEF"])
        XCTAssertEqual(result.missing, ["missing.jpg", "../DSC_0210.JPG"])
        XCTAssertEqual(try FriendPicks(list, in: [raw, jpeg]).matches, [jpeg, raw])
        XCTAssertEqual(try FriendPicks(text, in: [beach, raw, jpeg]).matches, [jpeg, beach])
        XCTAssertTrue(try FriendPicks("DSC_0210", in: [raw]).ids.isEmpty)
        XCTAssertThrowsError(try FriendPicks.text(for: [raw, other]))
        var invalid = raw
        invalid.name = "a.jpg\nb.jpg"
        XCTAssertThrowsError(try FriendPicks.text(for: [invalid]))
        XCTAssertThrowsError(try FriendPicks(" \n ", in: [raw]))
        XCTAssertThrowsError(try FriendPicks(String(repeating: "a", count: 65_537), in: [raw]))
    }

    func testGroups() {
        func item(_ time: TimeInterval?,_ detail: Int,_ eyes: Int=0,_ cast: Int=0,_ camera: String="Z") -> FrameReview {
            FrameReview(shot:photo(time,camera),detail:detail,clipped:0,people:1,checked:1,closed:eyes,
                        signature:Array(repeating:cast,count:66))
        }
        let winner = item(102,70)
        let entries = [item(100,90,1),winner,item(101,35),item(103,89,0,50),item(104,85,0,50,"D"),
                       item(170,50),item(nil,99),item(nil,97),FrameReview.unreadable(photo(171))]
        let auto = FrameReview.groups(entries,together:false)
        XCTAssertEqual(auto.count,7)
        XCTAssertEqual(auto.first?.count,3)
        XCTAssertEqual(FrameReview.suggestions(auto),[winner.id])
        let manual = FrameReview.groups(entries,together:true)
        XCTAssertEqual(manual.count,1)
        XCTAssertEqual(manual.first?.first?.id,entries[6].id)
        XCTAssertTrue(FrameReview.suggestions([Array(entries.suffix(2))]).isEmpty)
        XCTAssertEqual(FrameReview.suggestions([[entries[0]]]),[])
        let unknown = [item(101,80,0,0," "), item(102,60,0,0," ")]
        XCTAssertEqual(FrameReview.groups(unknown,together:false).count,2)
        XCTAssertEqual(FrameReview.groups(unknown,together:true).count,1)
        let continuous = (0...11).map { item(TimeInterval($0 * 2),60) }
        XCTAssertEqual(FrameReview.groups(continuous,together:false).map(\.count),[11,1])
    }

    func testReviewIgnoresRawEditsWhenProvided() async throws {
        let url = URL.documentsDirectory.appending(path: "FramePortFixtures/DSC_0060_DX_Lossless.NEF")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("未提供 NEF 样本。") }
        try FileManager.default.createDirectory(at: Paths.originals, withIntermediateDirectories: true)
        var photo = try await ImportWorker.shared.stage(url, name: url.lastPathComponent, origin: .phone, date: nil)
        defer { try? FileManager.default.removeItem(at: photo.original) }
        let engine = RenderEngine()
        let before = try await engine.reviewFrame(photo, limit: 800)
        photo.recipe.raw.ev = -2.0
        photo.recipe.crop.turns = 1
        photo.recipe.grade.exposure = 1.5
        let after = try await engine.reviewFrame(photo, limit: 800)
        XCTAssertEqual(after.source.recipe.raw.cameraPreview, true)
        XCTAssertEqual(before.source, after.source)
        XCTAssertEqual(before.image.pngData(), after.image.pngData())
        XCTAssertEqual(photo.recipe.raw.ev, -2.0)
    }

    func testEyesAndBlur() throws {
        let eye = [CGPoint(x:0.1,y:0.1),CGPoint(x:0.2,y:0.105),CGPoint(x:0.3,y:0.1),
                   CGPoint(x:0.22,y:0.095),CGPoint(x:0.17,y:0.09)]
        let face = DetectedFace(box:.zero,eyes:[eye,eye],lips:[])
        XCTAssertEqual(face.possiblyClosed(in:CGSize(width:400,height:400)),true)
        XCTAssertNil(face.possiblyClosed(in:CGSize(width:20,height:20)))
        let closed = [CGPoint(x:0.2,y:0.3),CGPoint(x:0.23,y:0.295),CGPoint(x:0.27,y:0.295),
                      CGPoint(x:0.3,y:0.3),CGPoint(x:0.27,y:0.305),CGPoint(x:0.23,y:0.305)]
        let side = closed.map { CGPoint(x:$0.x*0.4,y:$0.y) }
        let size = CGSize(width:400,height:400)
        XCTAssertEqual(DetectedFace(box:.zero,eyes:[closed,closed],lips:[]).possiblyClosed(in:size),true)
        XCTAssertNil(DetectedFace(box:.zero,eyes:[side,closed],lips:[]).possiblyClosed(in:size))
        let image = try XCTUnwrap(UIImage(contentsOfFile:XCTUnwrap(Demo.Portrait.url).path)?.cgImage)
        let source = CIImage(cgImage:image)
        let blurred = source.clampedToExtent().applyingGaussianBlur(sigma:12)
        let soft = try XCTUnwrap(CIContext().createCGImage(blurred,from:source.extent))
        let a = try FrameReview.analyze(photo(1),image:image)
        let b = try FrameReview.analyze(photo(2),image:soft)
        print("Portrait detail",a.detail,"defocused",b.detail)
        XCTAssertGreaterThan(a.detail,b.detail)
        XCTAssertGreaterThan(a.checked,0)
    }
}
