import XCTest
import UIKit
import CoreImage
@testable import FramePort

final class ColorTests: XCTestCase {
    private func stage(_ sample: Demo) async throws -> Shot {
        let url = try XCTUnwrap(sample.url)
        try FileManager.default.createDirectory(at: Paths.originals, withIntermediateDirectories: true)
        return try await ImportWorker.shared.stage(url, name: url.lastPathComponent, origin: .sample, date: nil)
    }

    private func save(_ image: UIImage, name: String) {
        let attachment = XCTAttachment(image: image, quality: .original)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func contact(_ frames: [(String, UIImage)], columns: Int, title: String, file: String) {
        let w = columns == 2 ? 434 : 275
        let h = columns == 2 ? 365 : 352
        let rows = (frames.count + columns - 1) / columns
        let size = CGSize(width: 28 + (w + 14) * columns - 14, height: 82 + (h + 52) * rows + 8)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let sheet = UIGraphicsImageRenderer(size: size, format: format).image { c in
            UIColor(white: 0.06, alpha: 1).setFill()
            c.fill(CGRect(origin: .zero, size: size))
            (title as NSString).draw(at: CGPoint(x: 18, y: 20), withAttributes: [
                .font: UIFont.systemFont(ofSize: 29, weight: .semibold), .foregroundColor: UIColor.white
            ])
            for (i, frame) in frames.enumerated() {
                let image = frame.1
                let x = 14 + i % columns * (w + 14), y = 74 + i / columns * (h + 52)
                let box = CGRect(x: x, y: y, width: w, height: h)
                let scale = max(CGFloat(w) / image.size.width, CGFloat(h) / image.size.height)
                let dw = image.size.width * scale, dh = image.size.height * scale
                c.cgContext.saveGState()
                c.cgContext.clip(to: box)
                image.draw(in: CGRect(x: box.midX - dw / 2, y: box.midY - dh / 2, width: dw, height: dh))
                c.cgContext.restoreGState()
                (frame.0 as NSString).draw(at: CGPoint(x: x, y: y + h + 9), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 19, weight: .medium),
                    .foregroundColor: i % columns == 0 ? UIColor(white: 0.75, alpha: 1) : UIColor(red: 1, green: 0.82, blue: 0.23, alpha: 1)
                ])
            }
        }
        save(sheet, name: file)
    }

    func testPinnedFilmsInBatchAndEditor() {
        let values = "蜜桃|海盐|原图|未知|海盐|旧时光"
        XCTAssertEqual(FilmGroup.personal.choices(pinned: values), [.blossom, .sea, .faded])
        XCTAssertEqual(FilmGroup.picks.choices(pinned: values), [.blossom, .sea, .faded, .clear, .cream, .warmFilm, .night])
        XCTAssertEqual(FilmGroup.daily.choices(pinned: values), FilmGroup.daily.choices)
        XCTAssertEqual(FilmGroup.picks.choices(pinned: ""), FilmGroup.picks.choices)
    }

    func testPaletteSamples() async throws {
        let groups: [(Demo,[Film])] = [
            (.Portrait, [.neutral, .cream, .blossom, .sun, .soft, .rose, .warmFilm, .cyanFilm]),
            (.Coast, [.neutral, .clear, .cloud, .sea, .street, .tea, .grove, .mist]),
            (.Summit, [.neutral, .amber, .mist, .cinema]),
            (.Night, [.neutral, .night, .tungsten, .silver])
        ]
        let visible = Set(groups.flatMap(\.1)).subtracting([.neutral])
        XCTAssertEqual(visible.count, 19)
        let categories = FilmGroup.allCases.filter { $0 != .previous && $0 != .personal }
        XCTAssertEqual(visible, Set(categories.flatMap(\.choices)))
        for (sample, filters) in groups {
            let shot = try await stage(sample)
            defer { try? FileManager.default.removeItem(at: shot.original) }
            var items = [(String, UIImage)]()
            for film in filters {
                let recipe = Recipe(grade: Grade(film: film, strength: film.startingStrength))
                let image = try await RenderEngine.shared.render(shot, recipe, limit: 640)
                items.append((film == .neutral ? "原图" : film.rawValue + "   " + film.startingStrength.formatted(.percent), image))
            }
            contact(items, columns: 4, title: "\(Brand.name)   /   " + sample.rawValue + "   ·   同图滤镜对比", file: "Looks-\(sample)")
        }
    }

    private func measure(_ image: UIImage) throws -> TonalStats {
        let source = CIImage(cgImage: try XCTUnwrap(image.cgImage))
        return try XCTUnwrap(TonalStats.measure(source, context: CIContext()))
    }

    func testAdaptiveToneOnSamples() async throws {
        var frames = [(String, UIImage)]()
        for sample in [Demo.Portrait, .Night, .Coast, .Summit] {
            let shot = try await stage(sample)
            defer { try? FileManager.default.removeItem(at: shot.original) }
            let engine = RenderEngine.shared
            let recipe = Recipe(grade: Grade(auto: true))
            let original = try await engine.render(shot, Recipe(), limit: 810)
            let result = try await engine.render(shot, recipe, limit: 810)
            let optional = try await engine.optimization(for: shot, recipe: recipe)
            let plan = try XCTUnwrap(optional)
            let before = try measure(original), after = try measure(result)
            print("TONE", sample, plan.scene.rawValue, "median", before.mid, after.mid,
                  "white", before.white, after.white, "clipped", before.clipped, after.clipped,
                  "faces", before.faces.map(\.brightness), after.faces.map(\.brightness))
            XCTAssertNotEqual(result.pngData(), original.pngData())
            XCTAssertLessThanOrEqual(after.clipped, before.clipped + 0.01)
            if sample == .Night {
                XCTAssertLessThan(after.mid - before.mid, 0.06)
            }
            if sample == .Portrait {
                XCTAssertTrue([.portrait, .backlit].contains(plan.scene))
                let face = try XCTUnwrap(before.faces.first), new = try XCTUnwrap(after.faces.first)
                XCTAssertLessThanOrEqual(abs(new.brightness - 0.63), abs(face.brightness - 0.63) + 0.02)
            }
            var zero = recipe
            zero.grade.autoMix = 0
            let reset = try await engine.render(shot, zero, limit: 810)
            XCTAssertEqual(reset.pngData(), original.pngData())
            frames.append((sample.rawValue + "  ·  原图", original))
            frames.append(("优化 85%  ·  " + plan.scene.rawValue, result))
            if sample == .Portrait {
                var marked = shot
                marked.recipe = Recipe(grade: Grade(film: .cream, strength: Film.cream.startingStrength, auto: true),
                                       cameraMark: CameraMark(canvas: .landscape))
                let url = try Paths.temporary("Portrait.jpg")
                defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
                try await engine.export(marked, kind: .jpg, limit: 1752, quality: 0.98, url: url)
                save(try XCTUnwrap(UIImage(contentsOfFile: url.path)), name: "PortraitMark")
            }
        }
        contact(frames, columns: 2, title: "\(Brand.name)   /   一键优化前后", file: "AutoCompare")
    }

    func testSceneLimits() {
        let low = TonalStats(low: 0.02, mid: 0.12, high: 0.52, white: 1, deep: 0.6, clipped: 0.004, color: 0.18,
                             neutral: .zero, faces: [])
        let bright = TonalStats(low: 0.41, mid: 0.78, high: 0.98, white: 1, deep: 0.01, clipped: 0.1, color: 0.1,
                                neutral: .zero, faces: [])
        let person = TonalStats(low: 0.05, mid: 0.44, high: 0.91, white: 0.96, deep: 0.21, clipped: 0.01, color: 0.2,
                                neutral: .zero, faces: [FaceLight(bounds: .init(x: 0.2, y: 0.2, width: 0.3, height: 0.35), brightness: 0.4)])
        XCTAssertEqual(AutoTone(stats: low).scene, .night)
        XCTAssertLessThan(AutoTone(stats: low).midtones, 0.04)
        XCTAssertEqual(AutoTone(stats: bright).scene, .bright)
        XCTAssertLessThan(AutoTone(stats: bright).highlights, 0)
        XCTAssertEqual(AutoTone(stats: person).scene, .backlit)
        XCTAssertGreaterThan(AutoTone(stats: person).shadows, 0)
        XCTAssertLessThan(AutoTone(stats: person).highlights, 0)
    }
}
