import XCTest
@testable import FramePort

final class LibraryTests: XCTestCase {
    @MainActor
    func testDuplicateRatingRecipeUndoAndReopen() async throws {
        let index = try Paths.temporary("index.json")
        let library = Library(catalog: index)
        defer {
            try? library.remove(Set(library.shots.map(\.id)))
            try? FileManager.default.removeItem(at: index.deletingLastPathComponent())
        }
        let mountain = try XCTUnwrap(Demo.Summit.url)
        let a = try await library.add(mountain, name: "a.jpg", origin: .sample)
        let b = try await library.add(XCTUnwrap(Demo.Coast.url), name: "b.jpg", origin: .sample)
        let duplicate = try await library.add(mountain, name: "renamed.jpg", origin: .phone)
        XCTAssertTrue(a.isNew)
        XCTAssertFalse(duplicate.isNew)
        XCTAssertEqual(duplicate.shot.id, a.shot.id)
        XCTAssertEqual(library.shots.count, 2)
        let ids: Set<UUID> = [a.shot.id, b.shot.id]
        try library.update([a.shot.id]) {
            $0.favorite = true
            $0.stars = 4
            $0.recipe.crop.ratio = .portrait
        }
        let before = library.shots
        try library.apply(Recipe(grade: Grade(film: .mono)), to: ids, full: false)
        XCTAssertTrue(library.canUndo)
        XCTAssertTrue(library.shots.allSatisfy { $0.recipe.grade.film == .mono })
        XCTAssertEqual(Library(catalog: index).shots, library.shots)
        library.restoreBatch()
        XCTAssertFalse(library.canUndo)
        XCTAssertEqual(library.shots, before)
        XCTAssertEqual(Library(catalog: index).shots, before)
        try library.remove([b.shot.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: b.shot.original.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: mountain.path))
    }

    @MainActor
    func testReimportRepairsOnlyTheOriginal() async throws {
        let index = try Paths.temporary("index.json")
        let library = Library(catalog: index)
        defer {
            try? library.remove(Set(library.shots.map(\.id)))
            try? FileManager.default.removeItem(at: index.deletingLastPathComponent())
        }
        let source = try XCTUnwrap(Demo.Coast.url)
        var photo = try await library.add(source, name: "coast.jpg", origin: .phone).shot
        photo.recipe.crop.turns = 1
        photo.recipe.grade.exposure = 0.25
        photo.recipe.text = "保留签名"
        photo.stars = 4
        photo.favorite = true
        try library.save(photo)
        // 相同内容从 Wi-Fi、USB 再次到达时，修复旧记录引用的文件，不把编辑历史留在坏副本上。
        try Data([1,2,3]).write(to: photo.original)
        let result = try await library.add(source, name: "NEW.JPG", origin: .camera, key: "new-key")
        photo.importedFrom = "new-key"
        XCTAssertTrue(result.isNew)
        XCTAssertEqual(result.shot, photo)
        XCTAssertEqual(try Data(contentsOf: photo.original), try Data(contentsOf: source))
        try FileManager.default.removeItem(at: photo.original)
        let incomplete = await library.unavailableImports()
        XCTAssertEqual(incomplete, [photo.id])
        XCTAssertEqual(photo.smartSkipReason, "原片不可用")
        let restored = try await CableImport.add(source,name:"copy.JPG",size:photo.bytes,date:nil,to:library)
        let available = await library.unavailableImports()
        XCTAssertTrue(available.isEmpty)
        XCTAssertNil(photo.smartSkipReason)
        XCTAssertEqual(library.repairRevision, 2)
        XCTAssertTrue(restored)
        XCTAssertEqual(Library(catalog: index).shots, [photo])
        XCTAssertEqual(try Data(contentsOf: photo.original), try Data(contentsOf: source))
        let duplicate = try await library.add(source,name:"again.jpg",origin:.phone)
        XCTAssertFalse(duplicate.isNew)
        XCTAssertEqual(duplicate.shot, photo)
    }

    @MainActor
    func testBatchMarkSkipsMissingAndPreservesEdits() async throws {
        let index = try Paths.temporary("mark.json")
        let library = Library(catalog: index)
        defer {
            try? library.remove(Set(library.shots.map(\.id)))
            try? FileManager.default.removeItem(at: index.deletingLastPathComponent())
        }
        let a = try await library.add(XCTUnwrap(Demo.Coast.url), name: "A.jpg", origin: .sample).shot
        let b = try await library.add(XCTUnwrap(Demo.Night.url), name: "B.jpg", origin: .sample).shot
        let c = try await library.add(XCTUnwrap(Demo.Summit.url), name: "C.jpg", origin: .phone).shot
        let ids = Set([a.id, b.id, c.id])
        try library.update([a.id]) {
            $0.recipe.cameraMark = CameraMark(custom: CaptureFields(iso: "50"))
            $0.recipe.grade.exposure = 0.32
            $0.recipe.crop.ratio = .post
            $0.recipe.text = "Light"
        }
        let before = library.shots
        try library.applyMark(CameraMark(canvas: .wide, custom: CaptureFields(iso: "400")), to: ids)
        let changed = try XCTUnwrap(library.shots.first(where: { $0.id == a.id }))
        XCTAssertEqual(changed.recipe.grade.exposure, 0.32)
        XCTAssertEqual(changed.recipe.crop.ratio, .post)
        XCTAssertEqual(changed.recipe.text, "Light")
        XCTAssertEqual(changed.recipe.cameraMark?.custom?.iso, "50")
        XCTAssertEqual(changed.recipe.cameraMark?.canvas, .wide)
        XCTAssertNil(library.shots.first(where: { $0.id == b.id })?.recipe.cameraMark?.custom)
        XCTAssertEqual(library.shots.first(where: { $0.id == b.id })?.recipe.cameraMark?.canvas, .wide)
        XCTAssertNil(library.shots.first(where: { $0.id == c.id })?.recipe.cameraMark)
        XCTAssertEqual(Library(catalog: index).shots, library.shots)
        library.restoreBatch()
        XCTAssertEqual(library.shots, before)
        try library.optimize(ids)
        XCTAssertTrue(library.shots.allSatisfy(\.recipe.grade.auto))
        XCTAssertEqual(library.shots.first { $0.id == a.id }?.recipe.grade.exposure, 0.32)
        XCTAssertEqual(library.shots.first { $0.id == a.id }?.recipe.cameraMark?.custom?.iso, "50")
        library.restoreBatch()
        XCTAssertEqual(library.shots, before)
        try library.applyMark(nil, to: ids)
        XCTAssertTrue(library.shots.allSatisfy { $0.recipe.cameraMark == nil })
        XCTAssertThrowsError(try library.applyMark(CameraMark(), to: [c.id]))
    }

    @MainActor
    func testCorruptIndexStaysReadOnly() throws {
        let index = try Paths.temporary("index.json")
        defer { try? FileManager.default.removeItem(at: index.deletingLastPathComponent()) }
        let damaged = Data("invalid file".utf8)
        try damaged.write(to: index)
        let library = Library(catalog: index)
        XCTAssertNotNil(library.alert)
        XCTAssertThrowsError(try library.saveLook("海", Grade(film: .shore)))
        XCTAssertEqual(try Data(contentsOf: index), damaged)
    }
}
