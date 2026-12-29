import XCTest
import CoreImage
import ImageIO
@testable import FramePort

final class PhotoTests: XCTestCase {
    private func staged(_ url: URL) async throws -> Shot {
        try FileManager.default.createDirectory(at: Paths.originals, withIntermediateDirectories: true)
        return try await ImportWorker.shared.stage(url, name: url.lastPathComponent, origin: .phone, date: nil)
    }

    private func imageProperties(_ url: URL) throws -> [CFString: Any] {
        let input = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(input, 0, nil) as? [CFString: Any])
    }

    func testZ50IIRawMatrixWhenProvided() async throws {
        let root = URL.documentsDirectory.appending(path: "FramePortFixtures")
        let names = ["DSC_0060_DX_Lossless.NEF", "DSC_0061_DX_HE_Star.NEF", "DSC_0062_DX_HE.NEF"]
        guard FileManager.default.fileExists(atPath: root.appending(path: names[0]).path) else {
            throw XCTSkip("未提供 Z50II 真机 NEF 样本。按 README 准备可选样本。")
        }
        for name in names {
            let url = root.appending(path: name)
            var photo = try await staged(url)
            defer { try? FileManager.default.removeItem(at: photo.original) }
            XCTAssertTrue(photo.raw)
            XCTAssertEqual(photo.ext, "nef")
            XCTAssertGreaterThan(photo.bytes, 10_000_000)
            let copy = root.appending(path: "copy-\(name)")
            defer { try? FileManager.default.removeItem(at: copy) }
            try await RenderEngine.shared.export(photo, kind: .original, limit: 0, quality: 1, url: copy)
            XCTAssertTrue(FileManager.default.contentsEqual(atPath: copy.path, andPath: url.path))
            let profile = try XCTUnwrap(photo.profile)
            print("RAW TEST", name, photo.model, "\(photo.width)x\(photo.height)", profile.mode.rawValue, photo.settings)
            guard profile.mode == .native else {
                if profile.mode == .preview {
                    let thumb = try await RenderEngine.shared.render(photo, Recipe(), limit: 1080)
                    XCTAssertGreaterThan(thumb.size.width, 0)
                    print("EMBEDDED", name, thumb.size)
                }
                do {
                    try await RenderEngine.shared.export(photo, kind: .jpg, limit: 2048, quality: 0.95, url: root.appending(path: "invalid.jpg"))
                    XCTFail("不可将内嵌预览冒充 RAW 显影")
                } catch { XCTAssertTrue(error is Note) }
                continue
            }
            photo.recipe.raw.ev = 0.4
            photo.recipe.raw.temperature = 6000
            let preview = try await RenderEngine.shared.render(photo, photo.recipe, limit: 1024)
            XCTAssertGreaterThan(preview.size.width, 300)
            let jpg = root.appending(path: name + ".jpg")
            defer { try? FileManager.default.removeItem(at: jpg) }
            try await RenderEngine.shared.export(photo, kind: .jpg, limit: 0, quality: 0.97, url: jpg)
            let props = try imageProperties(jpg)
            let width = try XCTUnwrap(props[kCGImagePropertyPixelWidth] as? Int)
            let height = try XCTUnwrap(props[kCGImagePropertyPixelHeight] as? Int)
            print("DEVELOPED", name, width, height)
            XCTAssertGreaterThan(width, 5000)
            XCTAssertGreaterThan(height, 3300)
            XCTAssertNil(props[kCGImagePropertyGPSDictionary])
            var embedded = photo
            embedded.recipe.raw.cameraPreview = true
            let camera = root.appending(path: name + "-camera.jpg")
            defer { try? FileManager.default.removeItem(at: camera) }
            try await RenderEngine.shared.export(embedded, kind: .jpg, limit: 0, quality: 0.97, url: camera)
            let cameraProps = try imageProperties(camera)
            XCTAssertEqual(cameraProps[kCGImagePropertyPixelWidth] as? Int, 5568)
            XCTAssertEqual(cameraProps[kCGImagePropertyPixelHeight] as? Int, 3712)
            XCTAssertNotEqual(try Data(contentsOf: camera), try Data(contentsOf: jpg))
            print("RAW TEST embedded", name, cameraProps[kCGImagePropertyPixelWidth] ?? 0, cameraProps[kCGImagePropertyPixelHeight] ?? 0)
            do {
                try await RenderEngine.shared.export(embedded, kind: .tiff, limit: 1080, quality: 1, url: root.appending(path: "invalid.tiff"))
                XCTFail("机内预览不应允许导出 16 位 TIFF")
            } catch { XCTAssertTrue(error is Note) }
            XCTAssertTrue(FileManager.default.contentsEqual(atPath: photo.original.path, andPath: url.path))
            if name == names[0] {
                let tiff = root.appending(path: "raw.tiff")
                defer { try? FileManager.default.removeItem(at: tiff) }
                try await RenderEngine.shared.export(photo, kind: .tiff, limit: 0, quality: 1, url: tiff)
                let tags = try imageProperties(tiff)
                XCTAssertEqual(tags[kCGImagePropertyDepth] as? Int, 16)
                XCTAssertEqual(tags[kCGImagePropertyPixelWidth] as? Int, width)
                XCTAssertNil(tags[kCGImagePropertyGPSDictionary])
            }
        }
    }

    func testSamplesFiltersAndOutputFiles() async throws {
        XCTAssertEqual(Demo.allCases.count, 4)
        for sample in Demo.allCases { XCTAssertNotNil(sample.url) }
        let url = try XCTUnwrap(Demo.Summit.url)
        var photo = try await staged(url)
        defer { try? FileManager.default.removeItem(at: photo.original) }
        let engine = RenderEngine.shared
        var styles = Set<Data>()
        for film in Film.allCases {
            let image = try await engine.render(photo, Recipe(grade: Grade(film: film)), limit: 200)
            styles.insert(try XCTUnwrap(image.pngData()))
        }
        XCTAssertEqual(styles.count, Film.allCases.count)
        photo.recipe.grade.auto = true
        photo.recipe.grade.film = .shore
        photo.recipe.crop.ratio = .square
        photo.recipe.crop.turns = 1
        photo.recipe.crop.mirror = true
        photo.recipe.crop.zoom = 1.2
        photo.recipe.crop.x = 0.25
        photo.recipe.crop.straight = 2
        photo.recipe.grade.grain = 0.4
        photo.recipe.grade.shadows = 0.3
        photo.recipe.grade.vignette = 0.2
        let preview = try await engine.render(photo, photo.recipe)
        XCTAssertEqual(preview.size.width, preview.size.height)
        for kind in [ExportKind.jpg, .png, .tiff, .heic] {
            let file = try Paths.temporary("result." + kind.ext)
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            try await engine.export(photo, kind: kind, limit: 512, quality: 0.95, url: file)
            let info = try imageProperties(file)
            XCTAssertEqual(info[kCGImagePropertyPixelWidth] as? Int, 512)
            XCTAssertEqual(info[kCGImagePropertyPixelHeight] as? Int, 512)
            if kind == .tiff { XCTAssertEqual(info[kCGImagePropertyDepth] as? Int, 16) }
        }
        for border in Border.allCases {
            photo.recipe.border = border
            photo.recipe.text = "旅行记录"
            photo.recipe.showDate = true
            let image = try await engine.render(photo, photo.recipe, limit: 480)
            XCTAssertNotNil(image.cgImage)
        }
        XCTAssertTrue(FileManager.default.contentsEqual(atPath: url.path, andPath: photo.original.path))
    }

    func testLUTValidationAndApplication() async throws {
        let identity = "TITLE \"demo\"\nLUT_3D_SIZE 2\n0 0 0\n1 0 0\n0 1 0\n1 1 0\n0 0 1\n1 0 1\n0 1 1\n1 1 1"
        XCTAssertEqual(try Cube(text: identity).data.count, 8 * 4 * MemoryLayout<Float>.size)
        for input in ["", "LUT_1D_SIZE 2", "LUT_3D_SIZE 2\n0 0 0", identity + "\n1 1 1", "LUT_3D_SIZE 4096", identity.replacingOccurrences(of: "0 0 0", with: "nan 0 0")] {
            XCTAssertThrowsError(try Cube(text: input))
        }
        let shot = try await staged(XCTUnwrap(Demo.Coast.url))
        let id = UUID()
        defer {
            try? FileManager.default.removeItem(at: shot.original)
            try? FileManager.default.removeItem(at: Paths.lut(id))
        }
        try identity.write(to: Paths.lut(id), atomically: true, encoding: .utf8)
        let result = try await RenderEngine.shared.render(shot, Recipe(grade: Grade(cubeID: id)), limit: 420)
        XCTAssertGreaterThan(result.size.width, 0)
    }

    func testRecipeRoundTripAndBatchBoundaries() throws {
        var first = Recipe()
        first.raw.ev = 0.55
        first.crop.ratio = .post
        first.text = "Name"
        var second = Recipe()
        second.grade.film = .noir
        second.grade.strength = 0.45
        let merged = first.applying(second, full: false)
        XCTAssertEqual(merged.raw, first.raw)
        XCTAssertEqual(merged.crop, first.crop)
        XCTAssertEqual(merged.text, first.text)
        XCTAssertEqual(merged.grade, second.grade)
        XCTAssertEqual(first.applying(second, full: true), second)
        XCTAssertEqual(try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(merged)), merged)
    }

    func testJPEGContentWinsOverRawFilename() throws {
        let jpeg = try XCTUnwrap(Demo.Summit.url)
        let shot = try Shot.read(jpeg, name: "pair.NEF", origin: .phone)
        XCTAssertFalse(shot.raw)
        XCTAssertNotEqual(shot.ext, "nef")
        XCTAssertFalse(shot.name.lowercased().hasSuffix(".nef"))
    }

    func testRejectInvalidSourceAndUploadSettings() throws {
        let file = try Paths.temporary("broken.nef")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try Data([0, 1, 2]).write(to: file)
        XCTAssertThrowsError(try Shot.read(file, name: "broken.nef", origin: .phone))
        for value in ["http://example.org", "https://a:b@example.org", "not a URL", "https://example.org/?a=b"] {
            XCTAssertThrowsError(try WebDAV.folder(value))
        }
        XCTAssertEqual(try WebDAV.folder("https://example.org/photos/").path, "/photos")
    }
}
