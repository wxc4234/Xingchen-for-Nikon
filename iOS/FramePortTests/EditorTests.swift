import XCTest
import UIKit
import Combine
@testable import FramePort

final class EditorTests: XCTestCase {
    private func stage(_ url: URL) async throws -> Shot {
        try FileManager.default.createDirectory(at: Paths.originals, withIntermediateDirectories: true)
        return try await ImportWorker.shared.stage(url, name: url.lastPathComponent, origin: .phone, date: nil)
    }

    func testFreeCropPositionAndRotation() async throws {
        let size = CGSize(width: 400, height: 320)
        let bounds = CGRect(origin: .zero, size: size)
        var framing = Framing()
        let drag = CropDrag(CGPoint(x: 393, y: 315), box: bounds)
        let resized = drag.updated(by: CGSize(width: -240, height: -160), in: size, ratio: nil)
        XCTAssertEqual(resized, CGRect(x: 0, y: 0, width: 160, height: 160))
        let moving = CropDrag(CGPoint(x: 80, y: 80), box: resized)
        let end = moving.updated(by: CGSize(width: 500, height: -20), in: size, ratio: nil)
        XCTAssertEqual(end, CGRect(x: 240, y: 0, width: 160, height: 160))
        framing.ratio = .free
        framing.window = CropWindow(end, in: size)
        XCTAssertEqual(framing.selection(in: size), end)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            UIColor.blue.setFill()
            renderer.fill(bounds)
            UIColor.red.setFill()
            renderer.fill(end)
        }
        let file = try Paths.temporary("quadrant.png")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try XCTUnwrap(image.pngData()).write(to: file)
        var shot = try await stage(file)
        defer { try? FileManager.default.removeItem(at: shot.original) }
        for rotation in 0..<4 {
            if rotation == 1 { framing.flip() }
            if rotation == 3 { framing.flip() }
            shot.recipe.crop = framing
            let preview = try await RenderEngine.shared.render(shot, shot.recipe, limit: 400)
            let saved = file.deletingLastPathComponent().appending(path: "out.png")
            try await RenderEngine.shared.export(shot, kind: .png, limit: 0, quality: 1, url: saved)
            for item in [preview, try XCTUnwrap(UIImage(contentsOfFile: saved.path))] {
                XCTAssertEqual(item.size, CGSize(width: 160, height: 160))
                let cg = try XCTUnwrap(item.cgImage)
                var pixel = [UInt8](repeating: 0, count: 4)
                pixel.withUnsafeMutableBytes { data in
                    let context = CGContext(data: data.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                    context?.interpolationQuality = .high
                    context?.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                }
                XCTAssertGreaterThan(pixel[0], 250)
                XCTAssertLessThan(pixel[2], 5)
            }
            framing.rotateClockwise()
        }
    }

    func testAllHandlesAndAspectConstraints() {
        let size = CGSize(width: 400, height: 600)
        let bounds = CGRect(origin: .zero, size: size)
        for ratio in Ratio.allCases {
            var frame = Framing()
            frame.setRatio(ratio, source: size)
            let rect = frame.selection(in: size)
            for x in [rect.minX, rect.midX, rect.maxX] {
                for y in [rect.minY, rect.midY, rect.maxY] {
                    let drag = CropDrag(CGPoint(x: x, y: y), box: rect)
                    for delta in [CGSize(width: 130, height: 70), CGSize(width: -250, height: -400),
                                  CGSize(width: 800, height: 800)] {
                        let result = drag.updated(by: delta, in: size, ratio: frame.aspect(in: size))
                        XCTAssertTrue(bounds.insetBy(dx: -0.01, dy: -0.01).contains(result))
                        XCTAssertGreaterThan(result.width, 0)
                        XCTAssertGreaterThan(result.height, 0)
                        if let aspect = frame.aspect(in: size) { XCTAssertEqual(result.width / result.height, aspect, accuracy: 0.0001) }
                    }
                }
            }
        }
        var legacy = Framing()
        legacy.ratio = .square
        legacy.zoom = 2
        legacy.x = 0.25
        legacy.y = 0.8
        XCTAssertEqual(legacy.selection(in: size), CGRect(x: 50, y: 320, width: 200, height: 200))
    }

    @MainActor
    private func verifyContinuous(_ shot: Shot, raw: Bool) async throws {
        let preview = PreviewController()
        var recipe = Recipe()
        var displays = [Double]()
        let observation = preview.$image.sink { result in
            if result != nil, let frame = preview.displayed, frame.live {
                displays.append(raw ? frame.recipe.raw.ev : frame.recipe.grade.exposure)
            }
        }
        defer { observation.cancel(); preview.stop() }
        preview.request(PreviewRequest(recipe: recipe, live: false), for: shot)
        let clock = ContinuousClock()
        let first = clock.now
        while preview.image == nil && first.duration(to: clock.now) < .seconds(8) {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotNil(preview.image)
        let start = clock.now
        let count = raw ? 132 : 90
        for index in 0..<count {
            let value = Double(index) / Double(count) * 2 - 1
            if raw { recipe.raw.ev = value }
            else { recipe.grade.exposure = value }
            preview.request(PreviewRequest(recipe: recipe, live: true), for: shot)
            try await Task.sleep(for: .milliseconds(10))
        }
        let duringDrag = displays
        print("PREVIEW", raw ? "NEF" : "JPEG", start.duration(to: clock.now), "输入", count, "拖动中显示", duringDrag.count)
        XCTAssertGreaterThan(Set(duringDrag).count, 1)
        XCTAssertEqual(duringDrag, duringDrag.sorted())
        let last = PreviewRequest(recipe: recipe, live: false)
        preview.request(last, for: shot)
        let stop = clock.now
        while preview.displayed != last && stop.duration(to: clock.now) < .seconds(8) {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(preview.displayed, last)
        XCTAssertNil(preview.failure)
        let final = try XCTUnwrap(preview.image)
        let exact = try await RenderEngine.shared.render(shot, recipe, limit: 1632)
        XCTAssertEqual(final.pngData(), exact.pngData())
    }

    @MainActor
    func testPreviewWhileFingerMoves() async throws {
        let shot = try await stage(XCTUnwrap(Demo.Coast.url))
        defer { try? FileManager.default.removeItem(at: shot.original) }
        try await verifyContinuous(shot, raw: false)
    }

    @MainActor
    func testRawPreviewWhileFingerMoves() async throws {
        let file = URL.documentsDirectory.appending(path: "FramePortFixtures/DSC_0060_DX_Lossless.NEF")
        guard FileManager.default.fileExists(atPath: file.path) else { throw XCTSkip("无 NEF 测试数据") }
        let shot = try await stage(file)
        defer { try? FileManager.default.removeItem(at: shot.original) }
        try await verifyContinuous(shot, raw: true)
    }

    func testLiveWhiteBalanceFollowsRawDevelopment() async throws {
        let file = URL.documentsDirectory.appending(path: "FramePortFixtures/DSC_0060_DX_Lossless.NEF")
        guard FileManager.default.fileExists(atPath: file.path) else { throw XCTSkip("无 NEF 测试数据") }
        let shot = try await stage(file)
        defer { try? FileManager.default.removeItem(at: shot.original) }
        let engine = RenderEngine()
        // 白平衡在手指松开前后走两条路径，两条曲线都应该随色温升高而变暖。
        func warmth(_ image: UIImage) throws -> Int {
            let cg = try XCTUnwrap(image.cgImage)
            var pixels = [UInt8](repeating: 0, count: 32 * 32 * 4)
            try pixels.withUnsafeMutableBytes { data in
                let context = try XCTUnwrap(CGContext(data: data.baseAddress, width: 32, height: 32, bitsPerComponent: 8,
                                                      bytesPerRow: 32 * 4, space: CGColorSpaceCreateDeviceRGB(),
                                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.interpolationQuality = .high
                context.draw(cg, in: CGRect(x: 0, y: 0, width: 32, height: 32))
            }
            return stride(from: 0, to: pixels.count, by: 4).reduce(0) { $0 + Int(pixels[$1]) - Int(pixels[$1 + 2]) } / 1024
        }
        var base = Recipe()
        base.raw.temperature = 5500
        let neutral = try await warmth(engine.render(shot, base, limit: 1632))
        for temperature in [3500.0, 8200.0] {
            var next = base
            next.raw.temperature = temperature
            let live = try await warmth(engine.render(shot, next, limit: 816, live: true))
            let actual = try await warmth(engine.render(shot, next, limit: 0))
            print("PREVIEW 白平衡", temperature, neutral, live, actual)
            let direction = temperature > 5500 ? 1 : -1
            XCTAssertGreaterThan((live - neutral) * direction, 2)
            XCTAssertGreaterThan((actual - neutral) * direction, 2)
        }
    }
}
