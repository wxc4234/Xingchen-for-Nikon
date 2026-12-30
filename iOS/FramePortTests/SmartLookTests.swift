import XCTest
import UIKit
@testable import FramePort

final class SmartLookTests: XCTestCase {
    private func flat(_ r: UInt8, _ g: UInt8, _ b: UInt8, face: Double? = nil) -> SmartAnalysis {
        SmartAnalysis(rgba: [r, g, b, 255], face: face)
    }

    func testScenesAndAdaptiveChoices() {
        let cases: [(SmartAnalysis, SmartScene, [String])] = [
            (flat(35, 23, 20, face: 0.2), .portrait, ["自然肤色", "奶油", "日系"]),
            (flat(230, 138, 60), .sunset, ["暖金", "电影感", "柔光"]),
            (flat(210, 228, 240), .snow, ["清透", "冷白", "蓝调"]),
            (flat(42, 14, 24), .night, ["黑金", "霓虹", "低饱和"]),
            (flat(80, 135, 160), .daylight, ["自然", "通透", "氛围"])
        ]
        for (source, scene, names) in cases {
            XCTAssertEqual(source.scene, scene)
            XCTAssertEqual(scene.choices, names)
            let options = names.map { source.recommendation($0, scene: scene) }
            XCTAssertEqual(Set(options.map { $0.table(protect: $0.protectSkin) }).count, 3)
            for look in options { XCTAssertTrue(look.valid) }
        }
        let dim = flat(80, 95, 100).recommendation("自然", scene: .daylight)
        let bright = flat(145, 160, 170).recommendation("自然", scene: .daylight)
        XCTAssertGreaterThan(dim.light[1], bright.light[1])
        XCTAssertFalse(dim.samePalette(as: bright))
        var adjusted = dim
        adjusted.strength = 23
        adjusted.protectSkin.toggle()
        XCTAssertTrue(adjusted.samePalette(as: dim))
    }

    func testReferenceColorLightAndSkin() throws {
        let neutral = flat(128, 128, 128)
        var match = neutral.matching(flat(225, 189, 154))
        XCTAssertEqual(match.strength, 65)
        XCTAssertTrue(match.protectSkin)
        XCTAssertFalse(match.syncLight)
        match.strength = 100
        let normal = match.table(protect: false)
        let protected = match.table(protect: true)
        let center = ((8 * 17 + 8) * 17 + 8) * 4
        let skin = ((7 * 17 + 9) * 17 + 12) * 4
        XCTAssertGreaterThan(normal[center], normal[center + 2])
        XCTAssertEqual(normal[center] * 0.2126 + normal[center+1] * 0.7152 + normal[center+2] * 0.0722, 0.5, accuracy: 0.0001)
        XCTAssertEqual(protected[center], normal[center])
        XCTAssertLessThan(abs(protected[skin] - 0.75), abs(normal[skin] - 0.75) * 0.3)
        match.syncLight = true
        XCTAssertGreaterThan(match.table(protect: true)[center], normal[center])
        let identity = neutral.matching(neutral).table(protect: true)
        XCTAssertEqual(identity[skin], 0.75, accuracy: 0.0001)
        XCTAssertTrue(normal.allSatisfy { (0...1).contains($0) })
    }

    func testPortableRecipeAndInvalidFiles() throws {
        let look = flat(128, 128, 128).matching(flat(230, 172, 97))
        let data = try look.fileData(cube: false)
        XCTAssertEqual(try SmartLook.decode(data), look)
        let cube = try Cube(text: String(decoding: look.fileData(cube: true), as: UTF8.self))
        XCTAssertEqual(cube.dimension, SmartLook.size)
        XCTAssertEqual(cube.data, look.table(protect: false).withUnsafeBytes { Data($0) })
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["version", "colorSpace", "name", "kind", "strength", "protectSkin",
                                         "syncLight", "warmth", "tint", "light", "saturation"])
        let invalid: [String: Any] = ["version": 2, "colorSpace": "P3", "kind": "unknown", "name": "\n",
                                      "strength": 101, "protectSkin": "yes", "warmth": [1, 2], "light": [0,0,90], "saturation": -1]
        for (key, value) in invalid {
            var bad = object
            bad[key] = value
            XCTAssertThrowsError(try SmartLook.decode(JSONSerialization.data(withJSONObject: bad)), key)
        }
        XCTAssertThrowsError(try SmartLook.decode(Data(repeating: 32, count: SmartLook.maxBytes + 1)))
    }

    @MainActor
    func testShelfBatchAndUndo() async throws {
        let index = try Paths.temporary("smart.json")
        try Data(#"{"shots":[],"looks":[]}"#.utf8).write(to: index)
        let library = Library(catalog: index)
        defer {
            try? library.remove(Set(library.shots.map(\.id)))
            try? FileManager.default.removeItem(at: index.deletingLastPathComponent())
        }
        XCTAssertTrue(library.smartLooks.isEmpty)
        let a = try await library.add(XCTUnwrap(Demo.Coast.url), name: "a.jpg", origin: .sample).shot
        let b = try await library.add(XCTUnwrap(Demo.Night.url), name: "b.jpg", origin: .sample).shot
        var missing = a
        missing.recipe.grade.cubeID = UUID()
        missing.recipe.grade.strength = 0
        XCTAssertNil(missing.smartSkipReason)
        missing.recipe.grade.strength = 0.5
        XCTAssertEqual(missing.smartSkipReason, "原有 LUT 不可用")
        let ids = Set([a.id, b.id])
        try library.update([a.id]) {
            $0.recipe.grade = Grade(film: .sea, strength: 0.63, auto: true, exposure: 0.35)
            $0.recipe.crop.ratio = .square
            $0.recipe.raw.ev = -0.85
            $0.recipe.cameraMark = CameraMark(custom: CaptureFields(iso: "50"))
        }
        try library.update([b.id]) { $0.recipe.text = "Night"; $0.recipe.border = .black }
        let prior = library.shots
        let first = try library.saveSmart(flat(60, 88, 93).matching(flat(240, 123, 90)), name: " 暖色 ")
        XCTAssertThrowsError(try library.saveSmart(first, name: "暖色"))
        let look = try library.saveSmart(first, name: "夏日", replacing: first.name)
        XCTAssertEqual(Library(catalog: index).smartLooks, [look])
        try library.applySmart(look, to: ids)
        try library.removeSmart(look.name)
        let reloaded = Library(catalog: index)
        XCTAssertTrue(reloaded.smartLooks.isEmpty)
        for (photo, saved) in zip(prior, reloaded.shots) {
            var expected = photo
            expected.recipe.grade.smart = look
            XCTAssertEqual(saved, expected)
        }
        library.restoreBatch()
        XCTAssertEqual(library.shots, prior)
        XCTAssertEqual(Library(catalog: index).shots, prior)
        XCTAssertFalse(library.canUndo)

        try library.update([b.id]) { $0.profile = RAWProfile(mode: .archive) }
        try library.applySmart(look, to: ids)
        XCTAssertNil(library.shots.first(where: { $0.id == b.id })?.recipe.grade.smart)
        var changed = try XCTUnwrap(library.shots.first { $0.id == a.id })
        changed.recipe.grade.exposure += 0.42
        try library.save(changed)
        library.restoreBatch()
        XCTAssertEqual(library.shots.first(where: { $0.id == a.id }), changed)
        XCTAssertThrowsError(try library.applySmart(look, to: [b.id]))
    }

    func testRenderAndExportPreserveManualEdits() async throws {
        let engine = RenderEngine()
        try FileManager.default.createDirectory(at: Paths.originals, withIntermediateDirectories: true)
        let url = try XCTUnwrap(Demo.Coast.url)
        var shot = try await ImportWorker.shared.stage(url, name: "coast.jpg", origin: .sample, date: nil)
        let output = try Paths.temporary("smart.png")
        defer {
            try? FileManager.default.removeItem(at: shot.original)
            try? FileManager.default.removeItem(at: output.deletingLastPathComponent())
        }
        shot.recipe.grade = Grade(film: .sea, strength: 0.67, auto: true, exposure: 0.2)
        shot.recipe.crop.ratio = .square
        shot.recipe.border = .paper
        let original = shot.recipe
        let source = try await engine.analyze(shot, recipe: original)
        let (target, _) = try await engine.reference(XCTUnwrap(Demo.Night.url))
        let before = try await engine.render(shot, original, limit: 560)
        var look = source.matching(target)
        look.strength = 0
        shot.recipe.grade.smart = look
        let zero = try await engine.render(shot, shot.recipe, limit: 560)
        XCTAssertEqual(try XCTUnwrap(before.pngData()), try XCTUnwrap(zero.pngData()))
        look.strength = 80
        look.syncLight = true
        shot.recipe.grade.smart = look
        let after = try await engine.render(shot, shot.recipe, limit: 560)
        XCTAssertNotEqual(try XCTUnwrap(before.pngData()), try XCTUnwrap(after.pngData()))
        XCTAssertEqual(before.size, after.size)
        let again = try await engine.analyze(shot, recipe: shot.recipe)
        XCTAssertEqual(again.levels, source.levels)
        XCTAssertEqual(again.warmth, source.warmth)

        // 选择图库中的照片做参考时，保留已应用的风格，忽略水印和边框。
        var reference = shot
        reference.recipe.text = "Reference"
        reference.recipe.showDate = true
        let (decorated, _) = try await engine.reference(reference)
        reference.recipe.border = .off
        reference.recipe.text = ""
        reference.recipe.showDate = false
        let (plain, _) = try await engine.reference(reference)
        XCTAssertEqual(decorated.levels, plain.levels)
        XCTAssertEqual(decorated.warmth, plain.warmth)
        reference.recipe.grade.smart = nil
        let (unstyled, _) = try await engine.reference(reference)
        XCTAssertNotEqual(unstyled.levels, plain.levels)
        try await engine.export(shot, kind: .png, limit: 780, quality: 1, url: output)
        let saved = try XCTUnwrap(UIImage(contentsOfFile: output.path))
        XCTAssertEqual(max(saved.size.width, saved.size.height), 780, accuracy: 2)
        let originalURL = output.deletingLastPathComponent().appending(path: "original.jpg")
        try await engine.export(shot, kind: .original, limit: 0, quality: 1, url: originalURL)
        XCTAssertTrue(FileManager.default.contentsEqual(atPath: originalURL.path, andPath: url.path))
        shot.recipe.grade.smart = nil
        XCTAssertEqual(shot.recipe, original)
        let restored = try await engine.render(shot, shot.recipe, limit: 560)
        XCTAssertEqual(restored.pngData(), before.pngData())
    }

    func testSceneAnalysisWithBundledPhotos() async throws {
        let engine = RenderEngine()
        try FileManager.default.createDirectory(at: Paths.originals, withIntermediateDirectories: true)
        for sample in Demo.allCases {
            let shot = try await ImportWorker.shared.stage(XCTUnwrap(sample.url), name: "image.jpg", origin: .sample, date: nil)
            defer { try? FileManager.default.removeItem(at: shot.original) }
            let source = try await engine.analyze(shot, recipe: Recipe())
            print("SMART SCENE", sample.rawValue, source.scene.rawValue, source.levels, source.face as Any)
            if sample == .Summit { XCTAssertEqual(source.scene, .sunset) }
            if sample == .Night { XCTAssertEqual(source.scene, .night) }
            if sample == .Coast { XCTAssertEqual(source.scene, .daylight) }
            if sample == .Portrait && source.face != nil { XCTAssertEqual(source.scene, .portrait) }
        }
    }

    func testProfessionalRecipe() throws {
        let base = flat(90,133,164).recommendation("暖调",scene:.daylight)
        var pro = ProColor()
        for (index,value) in [(0,20),(4,-32),(11,17),(20,9),(24,-6),(26,8),(28,-4),(34,13),
                              (36,215),(37,18),(38,30),(39,15),(40,45),(41,32),(42,-8),(43,10),
                              (44,-33),(45,20),(46,18)] { pro[index] = value }
        var combined = try XCTUnwrap(SmartLook.combining(base,with:pro))
        XCTAssertEqual(combined.version,2)
        XCTAssertEqual(combined.sourceStrength,base.strength)
        XCTAssertEqual(combined.strength,100)
        let values = try XCTUnwrap(combined.professional)
        XCTAssertEqual(Array(values[44...46]),[0,0,0])
        XCTAssertTrue(combined.valid)
        XCTAssertNil(SmartLook.combining(combined,with:pro))
        XCTAssertFalse(combined.samePalette(as:base))
        let original = combined.table(protect:true)
        XCTAssertNotEqual(original,base.table(protect:true))
        var independent = combined
        independent.protectSkin = false
        XCTAssertNotEqual(independent.table(), independent.table(protect:false))
        independent.professional?[47] = 1
        XCTAssertEqual(independent.table(), independent.table(protect:false))
        combined.strength = 0
        var empty = base
        empty.strength = 0
        XCTAssertEqual(combined.table(protect:true),empty.table(protect:true))
        combined.strength = 73
        let json = try combined.fileData(cube:false)
        XCTAssertEqual(combined,try SmartLook.decode(json))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with:json) as? [String:Any])
        for key in ["local","mask","photo","latitude","path","referenceImage","crop","signature"] {
            XCTAssertNil(object[key])
        }
        for (key,value) in [("sourceStrength",-1 as Any),("professional",[1,2] as Any),("version",1 as Any)] {
            var bad=object
            bad[key]=value
            XCTAssertThrowsError(try SmartLook.decode(JSONSerialization.data(withJSONObject:bad)))
        }
        let dir = URL.documentsDirectory.appending(path:"FramePortFixtures")
        if FileManager.default.fileExists(atPath:dir.path) {
            try json.write(to:dir.appending(path:"iOSPro.json"))
            try combined.fileData(cube:true).write(to:dir.appending(path:"iOSPro.cube"))
        }
    }

    func testAndroidProfessionalFileWhenProvided() throws {
        let dir = URL.documentsDirectory.appending(path:"FramePortFixtures")
        let input = dir.appending(path:"AndroidPro.json")
        guard FileManager.default.fileExists(atPath:input.path) else { throw XCTSkip("未提供 Android 专业调色配方") }
        let look = try SmartLook.read(input)
        XCTAssertEqual(look.version,2)
        let actual = try Cube(file:dir.appending(path:"AndroidPro.cube"))
        let expected = look.table(protect:false)
        XCTAssertEqual(actual.dimension,SmartLook.size)
        let delta = actual.data.withUnsafeBytes { bytes in
            let table = bytes.bindMemory(to:Float.self)
            return zip(table,expected).reduce(Float(0)) { max($0,abs($1.0-$1.1)) }
        }
        print("Android professional recipe",look.name,"max channel delta",delta)
        XCTAssertLessThan(delta,0.000002)
    }

    func testAndroidFileWhenProvided() throws {
        let dir = URL.documentsDirectory.appending(path: "FramePortFixtures")
        let input = dir.appending(path: "AndroidLook.json")
        guard FileManager.default.fileExists(atPath: input.path) else { throw XCTSkip("未提供 Android 导出的配方。") }
        let look = try SmartLook.read(input)
        XCTAssertEqual(look, try SmartLook.decode(look.fileData(cube: false)))
        try look.fileData(cube: false).write(to: dir.appending(path: "iOSLook.json"))
        try look.fileData(cube: true).write(to: dir.appending(path: "iOSLook.cube"))
        print("SMART CROSS", look.name, look.strength, look.protectSkin, look.syncLight)
    }

    func testSmartNefWhenProvided() async throws {
        let url = URL.documentsDirectory.appending(path: "FramePortFixtures/DSC_0060_DX_Lossless.NEF")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("未提供 NEF 样本。") }
        try FileManager.default.createDirectory(at: Paths.originals, withIntermediateDirectories: true)
        var shot = try await ImportWorker.shared.stage(url, name: url.lastPathComponent, origin: .phone, date: nil)
        let out = try Paths.temporary("smart.jpg")
        defer {
            try? FileManager.default.removeItem(at: shot.original)
            try? FileManager.default.removeItem(at: out.deletingLastPathComponent())
        }
        XCTAssertEqual(shot.profile?.mode, .native)
        let engine = RenderEngine()
        shot.recipe.raw.ev = 0.26
        let source = try await engine.analyze(shot, recipe: shot.recipe)
        let before = try await engine.render(shot, shot.recipe, limit: 816)
        shot.recipe.grade.smart = source.recommendation("暖调", scene: source.scene)
        let styled = try await engine.render(shot, shot.recipe, limit: 816)
        XCTAssertNotEqual(before.pngData(), styled.pngData())
        try await engine.export(shot, kind: .jpg, limit: 1024, quality: 0.9, url: out)
        XCTAssertEqual(UIImage(contentsOfFile: out.path)?.size.width, 1024)
        XCTAssertTrue(FileManager.default.contentsEqual(atPath: shot.original.path, andPath: url.path))
    }
}
