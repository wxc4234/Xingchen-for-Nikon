import XCTest
import AVFoundation
@testable import FramePort

final class MovieTests: XCTestCase {
    @MainActor
    func testImportAndReplayWhenProvided() async throws {
        let source = URL.documentsDirectory.appending(path:"FramePortFixtures/Clip.mp4")
        guard FileManager.default.fileExists(atPath:source.path) else { throw XCTSkip("请提供 Clip.mp4") }
        let folder = try Paths.temporary("index.json")
        let library = Library(catalog:folder)
        defer {
            for item in library.movies { try? library.removeMovie(item) }
            try? FileManager.default.removeItem(at:folder.deletingLastPathComponent())
        }
        let partial = folder.deletingLastPathComponent().appendingPathComponent("test.part.mp4")
        try FileManager.default.copyItem(at:source,to:partial)
        let added = try await library.addMovie(partial,name:"test.mp4",downloaded:true)
        // 模拟断点缓存被下一次传输复用。不能把图库原件做成缓存的硬链接。
        let cache = try FileHandle(forWritingTo:partial)
        try cache.truncate(atOffset:0)
        try cache.close()
        let duplicate = try await library.addMovie(source,name:"another.mov",key:"card-1")
        XCTAssertTrue(added)
        XCTAssertFalse(duplicate)
        XCTAssertTrue(library.shots.isEmpty)
        XCTAssertEqual(library.movies.count,1)
        let clip = try XCTUnwrap(Library(catalog:folder).movies.first)
        XCTAssertEqual(clip.importedFrom,"card-1")
        XCTAssertEqual(try Data(contentsOf:source),try Data(contentsOf:clip.url))
        try Data([0,1]).write(to:clip.url)
        let stale = await library.unavailableImports()
        XCTAssertEqual(stale,[clip.id])
        let fixed = try await library.addMovie(source,name:"new.mp4")
        let current = await library.unavailableImports()
        XCTAssertTrue(current.isEmpty)
        XCTAssertTrue(fixed)
        XCTAssertEqual(library.movies.map(\.id),[clip.id])
        XCTAssertEqual(try Data(contentsOf:clip.url),try Data(contentsOf:source))
        try FileManager.default.removeItem(at:clip.url)
        let repaired = try await library.addMovie(source,name:"again.mp4")
        XCTAssertTrue(repaired)
        XCTAssertEqual(Library(catalog:folder).movies.map(\.id),[clip.id])
        let asset = AVURLAsset(url:clip.url)
        let playable = try await asset.load(.isPlayable)
        XCTAssertTrue(playable)
        let picture = try await AVAssetImageGenerator(asset:asset).image(at:.zero)
        print("Video decoded",picture.image.width,picture.image.height,clip.seconds,"duration",clip.bytes,"bytes")
        let bad = folder.deletingLastPathComponent().appendingPathComponent("broken.mov")
        try Data([0,0,1,2,3]).write(to:bad)
        do { _ = try await library.addMovie(bad,name:"broken.mov");XCTFail("不应导入损坏文件") }
        catch { XCTAssertEqual(library.movies.count,1) }
        try library.removeMovie(clip)
        XCTAssertTrue(Library(catalog:folder).movies.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath:clip.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath:source.path))
    }

    @MainActor
    func testDemoVideoFormatDoesNotReplaceCameraPreference() throws {
        let suite = UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let url = try Paths.temporary("index.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let library = Library(catalog: url)
        let store = CameraStore(library: library, preferences: prefs)
        XCTAssertEqual(store.receiverFormat, .raw)
        store.receiverFormat = .rendered
        store.connect(demo: true)
        XCTAssertTrue(store.simulated)
        store.receiverFormat = .movies
        XCTAssertEqual(store.receiverFormat, .movies)
        XCTAssertEqual(store.autoFormat, .rendered)
        store.disconnect(abrupt: true)
        XCTAssertEqual(store.receiverFormat, .rendered)
        XCTAssertEqual(CameraStore(library: library, preferences: prefs).receiverFormat, .rendered)
    }

    func testVideoCardFilters() throws {
        var bytes = Data()
        bytes.put(UInt32(1))
        bytes.put(UInt16(0x300D))
        bytes.put(UInt16(0))
        bytes.put(UInt32(3_200_000_000))
        bytes.append(Data(count:40))
        let name = "Z_0001.MOV"
        bytes.put(UInt8(name.utf16.count+1))
        for c in name.utf16 { bytes.put(c) }
        bytes.put(UInt16(0))
        let file = try XCTUnwrap(CameraFile(id:3,data:bytes,device:"Nikon"))
        XCTAssertTrue(file.movie)
        for size: UInt32 in [0, .max] {
            var writing = bytes
            var length = Data()
            length.put(size)
            writing.replaceSubrange(8..<12, with: length)
            if size == 0 { XCTAssertNil(try CameraFile(id: 3, data: writing, device: "Nikon")) }
            let pending = try XCTUnwrap(CameraFile(id: 3, data: writing, device: "Nikon", includePending: true))
            XCTAssertTrue(pending.waitingForSize)
        }
        XCTAssertFalse(file.waitingForSize)
        XCTAssertTrue(TransferFormat.all.includes(file))
        XCTAssertTrue(TransferFormat.movies.includes(file))
        XCTAssertFalse(TransferFormat.raw.includes(file))
        XCTAssertFalse(TransferFormat.rendered.includes(file))
        XCTAssertEqual(Int(file.size),3_200_000_000)
        let jpegName = "Z_0001.JPG"
        var photoBytes = Data(bytes.prefix(52))
        photoBytes.put(UInt8(jpegName.utf16.count+1))
        for c in jpegName.utf16 { photoBytes.put(c) }
        photoBytes.put(UInt16(0))
        let photo = try XCTUnwrap(CameraFile(id:4,data:photoBytes,device:"Nikon"))
        let items = [file, photo]
        let picked = Set([file.key, photo.key])
        let selection = CardSelection(loaded: items, visible: [photo], picked: picked)
        XCTAssertEqual(selection.files.map(\.key), [file.key, photo.key])
        XCTAssertEqual(selection.hidden, 1)
        XCTAssertTrue(selection.allVisible)
        XCTAssertEqual(selection.toggleVisible(picked), [file.key])
        let reset = CardSelection(loaded: items, visible: [photo], picked: [file.key])
        XCTAssertFalse(reset.allVisible)
        XCTAssertEqual(reset.toggleVisible([file.key]), picked)
        let empty = CardSelection(loaded: [photo], visible: [], picked: picked)
        XCTAssertEqual(empty.files.map(\.key), [photo.key])
        XCTAssertFalse(empty.allVisible)
        XCTAssertEqual(empty.hidden, 1)
        for demo in [true,false] {
            XCTAssertFalse(TransferFormat.all.receives(file,demo:demo))
            XCTAssertTrue(TransferFormat.movies.receives(file,demo:demo))
            XCTAssertTrue(TransferFormat.all.receives(photo,demo:demo))
            XCTAssertFalse(TransferFormat.movies.receives(photo,demo:demo))
        }
        XCTAssertTrue(TransferFormat.raw.receives(photo,demo:true))
        XCTAssertFalse(TransferFormat.raw.receives(photo,demo:false))
        XCTAssertTrue(TransferFormat.rendered.receives(photo,demo:false))
    }
}
