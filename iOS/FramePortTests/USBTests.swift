import XCTest
import ImageIO
@testable import FramePort

final class USBTests: XCTestCase {
    @MainActor
    func testVerifyBeforeImport() async throws {
        let source = try XCTUnwrap(Demo.Portrait.url)
        let size = Int64(try XCTUnwrap(source.resourceValues(forKeys:[.fileSizeKey]).fileSize))
        let index = try Paths.temporary("index.json")
        let library = Library(catalog:index)
        defer {
            try? library.remove(Set(library.shots.map(\.id)))
            try? FileManager.default.removeItem(at:index.deletingLastPathComponent())
        }
        XCTAssertTrue(CableImport.supported("x.NEF"))
        XCTAssertTrue(CableImport.supported("x.MOV"))
        XCTAssertFalse(CableImport.supported("x.xmp"))
        do {
            _ = try await CableImport.add(source,name:"DSC_1.JPG",size:size+1,date:nil,to:library)
            XCTFail("截断文件不可入库")
        } catch { XCTAssertTrue(library.shots.isEmpty) }
        let first = try await CableImport.add(source,name:"DCIM/DSC_1.JPG",size:size,date:nil,to:library)
        let second = try await CableImport.add(source,name:"copy.jpg",size:size,date:nil,to:library)
        XCTAssertTrue(first)
        XCTAssertFalse(second)
        XCTAssertEqual(library.shots.count,1)
        let saved = try XCTUnwrap(library.shots.first)
        XCTAssertEqual(saved.origin,.camera)
        XCTAssertEqual(try Data(contentsOf:source),try Data(contentsOf:saved.original))
        XCTAssertTrue(FileManager.default.fileExists(atPath:source.path))
    }

    // 从已下载的临时文件开始。机身枚举、线缆传输需要另做真机验证。
    @MainActor
    func testRawEditArchiveAndExportWhenProvided() async throws {
        let source = URL.documentsDirectory.appending(path:"FramePortFixtures/DSC_0060_DX_Lossless.NEF")
        let fm = FileManager.default
        guard fm.fileExists(atPath:source.path) else { throw XCTSkip("请提供 Z 50II 无损 NEF") }
        let size = Int64(try XCTUnwrap(source.resourceValues(forKeys:[.fileSizeKey]).fileSize))
        let index = try Paths.temporary("source.json")
        let folder = index.deletingLastPathComponent()
        let library = Library(catalog:index)
        defer {
            try? library.remove(Set(library.shots.map(\.id)))
            try? fm.removeItem(at:folder)
        }
        let added = try await CableImport.add(source,name:source.lastPathComponent,size:size,date:nil,to:library)
        XCTAssertTrue(added)
        var photo = try XCTUnwrap(library.shots.first)
        XCTAssertEqual(photo.profile?.mode,.native)
        photo.recipe.raw.ev = 0.26
        let engine = RenderEngine()
        let scene = try await engine.analyze(photo,recipe:photo.recipe)
        photo.recipe.grade.smart = scene.recommendation("暖调",scene:scene.scene)
        var pro = ProColor()
        pro[4] = -24
        pro[25] = 7
        pro[39] = 20
        photo.recipe.grade.pro = pro
        photo.recipe.crop.turns = 1
        photo.recipe.crop.keystone = Keystone(vertical:16,horizontal:-9)
        let before = try await engine.render(photo,photo.recipe,limit:320)
        photo.recipe.local = LocalEdits(layers:[LocalMask(kind:.radial,ev:63),
            LocalMask(kind:.brush,ev:-52,strokes:[MaskStroke(erase:false,width:160,
                points:[CGPoint(x:0.5,y:0.32),CGPoint(x:0.83,y:0.38)])])],
            fixes:[SpotFix(target:CGPoint(x:0.2,y:0.2),sample:CGPoint(x:0.26,y:0.2),size:24)])
        let after = try await engine.render(photo,photo.recipe,limit:320)
        XCTAssertNotEqual(before.pngData(),after.pngData())
        try library.save(photo)
        let backup = try await LibraryArchive.shared.write(library.snapshot())
        defer { try? fm.removeItem(at:backup.deletingLastPathComponent()) }
        try library.remove([photo.id])
        let stage = try await LibraryArchive.shared.unpack(backup)
        defer { stage.discard() }
        _ = try library.merge(stage)
        let restored = try XCTUnwrap(Library(catalog:index).shots.first)
        XCTAssertEqual(restored.recipe,photo.recipe)
        XCTAssertTrue(fm.contentsEqual(atPath:source.path,andPath:restored.original.path))
        let jpg = folder.appending(path:"full.jpg")
        try await engine.export(restored,kind:.jpg,limit:0,quality:0.96,url:jpg)
        let jpgSource = try XCTUnwrap(CGImageSourceCreateWithURL(jpg as CFURL,nil))
        let info = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(jpgSource,0,nil) as? [CFString:Any])
        let w = try XCTUnwrap(info[kCGImagePropertyPixelWidth] as? Int)
        let h = try XCTUnwrap(info[kCGImagePropertyPixelHeight] as? Int)
        XCTAssertGreaterThan(w,3300)
        XCTAssertGreaterThan(h,5000)
        XCTAssertNil(info[kCGImagePropertyGPSDictionary])
        print("NEF USB staging, edited archive restore, original unchanged, rotated JPEG \(w)x\(h)")
    }

    @MainActor
    func testMovieAndCancelWhenProvided() async throws {
        let source = URL.documentsDirectory.appending(path:"FramePortFixtures/Clip.mp4")
        guard FileManager.default.fileExists(atPath:source.path) else { throw XCTSkip("请提供 Clip.mp4") }
        let size = Int64(try XCTUnwrap(source.resourceValues(forKeys:[.fileSizeKey]).fileSize))
        let index = try Paths.temporary("index.json")
        let library = Library(catalog:index)
        defer {
            for item in library.movies { try? library.removeMovie(item) }
            try? FileManager.default.removeItem(at:index.deletingLastPathComponent())
        }
        let canceled = Task { @MainActor in
            try await CableImport.add(source,name:"Clip.mp4",size:size,date:nil,to:library)
        }
        canceled.cancel()
        do { _ = try await canceled.value; XCTFail("应取消") }
        catch is CancellationError { XCTAssertTrue(library.movies.isEmpty) }
        let result = try await CableImport.add(source,name:"Clip.mp4",size:size,date:nil,to:library)
        XCTAssertTrue(result)
        XCTAssertTrue(library.shots.isEmpty)
        XCTAssertEqual(library.movies.count,1)
    }
}
