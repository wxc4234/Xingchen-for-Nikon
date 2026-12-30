import XCTest
import CryptoKit
@testable import FramePort

final class ArchiveTests: XCTestCase {
    @MainActor
    func testMergeRoundTrip() async throws {
        let fm = FileManager.default
        let index = try Paths.temporary("source.json")
        defer { try? fm.removeItem(at:index.deletingLastPathComponent()) }
        let library = Library(catalog:index)
        let cube = index.deletingLastPathComponent().appendingPathComponent("海风.cube")
        let identity = "LUT_3D_SIZE 2\n0 0 0\n1 0 0\n0 1 0\n1 1 0\n0 0 1\n1 0 1\n0 1 1\n1 1 1\n"
        try identity.write(to:cube,atomically:true,encoding:.utf8)
        let grade = try await library.importLUT(cube)
        let lut = Paths.lut(try XCTUnwrap(grade.cubeID))
        defer { try? fm.removeItem(at:lut) }
        let result = try await library.add(try XCTUnwrap(Demo.Portrait.url),name:"DSC.jpg",origin:.camera)
        var shot = result.shot
        defer { try? fm.removeItem(at:shot.original) }
        let smart = try library.saveSmart(.init(name:"自然",kind:.recommendation,strength:67,protectSkin:true,
            syncLight:false,warmth:[3,2,1],tint:[0,1,1],light:[1,2,3],saturation:1),name:"秋天")
        var pro = ProColor()
        pro[3] = 20
        pro[26] = 7
        shot.favorite = true
        shot.stars = 5
        shot.recipe.grade = grade
        shot.recipe.grade.smart = smart
        shot.recipe.grade.pro = pro
        shot.recipe.crop.keystone = Keystone(vertical:10,horizontal:-6)
        shot.recipe.local = LocalEdits(layers:[LocalMask(kind:.brush,ev:40,
            strokes:[MaskStroke(erase:false,width:45,points:[CGPoint(x:0.25,y:0.4)])])],
            fixes:[SpotFix(target:.zero,sample:CGPoint(x:0.3,y:0.4),size:18)])
        try library.save(shot)
        let video = URL.documentsDirectory.appending(path:"FramePortFixtures/Clip.mp4")
        if fm.fileExists(atPath:video.path) { _ = try await library.addMovie(video,name:"Clip.mp4") }
        let clips = library.movies
        defer { for clip in clips { try? fm.removeItem(at:clip.url) } }
        let archive = try await LibraryArchive.shared.write(library.snapshot())
        defer { try? fm.removeItem(at:archive.deletingLastPathComponent()) }
        try library.remove([shot.id])
        for clip in clips { try library.removeMovie(clip) }
        try fm.removeItem(at:lut)
        let stage = try await LibraryArchive.shared.unpack(archive)
        defer { stage.discard() }
        let failed = Library(catalog:index.deletingLastPathComponent().appending(path:"missing/index.json"))
        XCTAssertThrowsError(try failed.merge(stage))
        XCTAssertFalse(fm.fileExists(atPath:shot.original.path))
        XCTAssertFalse(fm.fileExists(atPath:lut.path))
        XCTAssertTrue(failed.shots.isEmpty)

        let destination = index.deletingLastPathComponent().appendingPathComponent("restored.json")
        let restored = Library(catalog:destination)
        let reload = try await LibraryArchive.shared.unpack(archive)
        defer { reload.discard() }
        print(try restored.merge(reload))
        let saved = Library(catalog:destination)
        XCTAssertEqual(saved.shots.first,shot)
        XCTAssertEqual(saved.movies,clips)
        XCTAssertEqual(saved.looks.first?.grade,grade)
        XCTAssertEqual(saved.smartLooks.first,smart)
        XCTAssertEqual(try String(contentsOf:lut,encoding:.utf8),identity)
        XCTAssertEqual(try Data(contentsOf:shot.original),try Data(contentsOf:XCTUnwrap(Demo.Portrait.url)))
        try saved.update([shot.id]) { $0.stars = 2; $0.recipe.grade.exposure = 1.25 }
        let again = try await LibraryArchive.shared.unpack(archive)
        defer { again.discard() }
        print(try saved.merge(again))
        XCTAssertEqual(saved.shots.count,1)
        XCTAssertEqual(saved.shots.first?.stars,2)
        XCTAssertEqual(saved.shots.first?.recipe.grade.exposure,1.25)
        XCTAssertEqual(saved.looks.count,1)
        XCTAssertEqual(saved.smartLooks.count,1)

        try Data([1,2]).write(to:shot.original)
        for clip in clips { try fm.removeItem(at:clip.url) }
        let repair = try await LibraryArchive.shared.unpack(archive)
        defer { repair.discard() }
        let summary = try saved.merge(repair)
        XCTAssertTrue(summary.contains("补全原件"))
        XCTAssertEqual(saved.shots.count,1)
        XCTAssertEqual(saved.shots.first?.stars,2)
        XCTAssertEqual(saved.shots.first?.recipe.grade.exposure,1.25)
        XCTAssertEqual(try Data(contentsOf:shot.original),try Data(contentsOf:XCTUnwrap(Demo.Portrait.url)))
        for clip in clips { XCTAssertEqual(try Data(contentsOf:clip.url),try Data(contentsOf:video)) }
    }

    @MainActor
    func testRepairRollsBackWhenAnotherOriginalConflicts() async throws {
        let fm = FileManager.default
        let index = try Paths.temporary("original.json")
        let library = Library(catalog:index)
        defer {
            try? library.remove(Set(library.shots.map(\.id)))
            try? fm.removeItem(at:index.deletingLastPathComponent())
        }
        let source = try XCTUnwrap(Demo.Summit.url)
        let other = try await library.add(try XCTUnwrap(Demo.Night.url),name:"B.jpg",origin:.phone).shot
        let photo = try await library.add(source,name:"A.jpg",origin:.phone).shot
        let archive = try await LibraryArchive.shared.write(library.snapshot())
        defer { try? fm.removeItem(at:archive.deletingLastPathComponent()) }
        let stage = try await LibraryArchive.shared.unpack(archive)
        defer { stage.discard() }
        try library.remove([other.id])
        try Data([1,2,3]).write(to:photo.original)
        // 第二个目标在校验后被占用，第一张原件必须恢复为合并前状态，不能覆盖新来的文件。
        try Data([4,5]).write(to:other.original)
        defer { try? fm.removeItem(at:other.original) }
        XCTAssertThrowsError(try library.merge(stage))
        XCTAssertEqual(try Data(contentsOf:photo.original),Data([1,2,3]))
        XCTAssertEqual(try Data(contentsOf:other.original),Data([4,5]))
        XCTAssertEqual(library.shots,[photo])
    }

    @MainActor
    func testRejectDamageAndUnsafeRecords() async throws {
        let index = try Paths.temporary("archive.json")
        let library = Library(catalog:index)
        let fm = FileManager.default
        defer {
            try? library.remove(Set(library.shots.map(\.id)))
            try? fm.removeItem(at:index.deletingLastPathComponent())
        }
        let photo = try await library.add(try XCTUnwrap(Demo.Summit.url),name:"A.jpg",origin:.phone).shot
        let archive = try await LibraryArchive.shared.write(library.snapshot())
        defer { try? fm.removeItem(at:archive.deletingLastPathComponent()) }
        let bytes = try Data(contentsOf:archive)
        var damaged = bytes, header = bytes
        damaged[damaged.endIndex-2] ^= 1
        header[25] ^= 2
        for data in [damaged,header,Data(bytes.dropLast(1)),bytes+Data([0]),Data("OTHER".utf8)] {
            try data.write(to:archive)
            do {
                let stage = try await LibraryArchive.shared.unpack(archive)
                stage.discard()
                XCTFail("损坏备份不能进入合并阶段")
            } catch { XCTAssertEqual(library.shots.first,photo) }
        }
        var album = try library.snapshot()
        album.shots[0].recipe.crop.turns = -1
        XCTAssertThrowsError(try ArchiveIndex(album:album,luts:[]).parts())
        album.shots[0].recipe.crop.turns = 0
        album.shots[0].name = "../x.jpg"
        XCTAssertThrowsError(try ArchiveIndex(album:album,luts:[]).parts())
        XCTAssertNil(ProColor(parameters:Array(repeating:Int.max,count:48)))
        let canceled = Task { try await LibraryArchive.shared.write(album) }
        canceled.cancel()
        do { _ = try await canceled.value;XCTFail("应取消") }
        catch is CancellationError {}
        XCTAssertTrue(fm.fileExists(atPath:photo.original.path))
    }
}
