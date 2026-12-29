import XCTest
import ImageIO
import UIKit
@testable import FramePort

final class CameraMarkTests: XCTestCase {
    func testNineFacesAndOldWatermarks() throws {
        let old = try JSONDecoder().decode(CameraMark.self, from: Data(#"{"canvas":"4:3","blur":0.67}"#.utf8))
        XCTAssertEqual(old.font, .classic)
        XCTAssertEqual(old.scale, 1)
        XCTAssertEqual(old.color, .snow)
        let fields = CaptureFields(camera: "Nikon Z 50II", focal: "21", aperture: "3.5", shutter: "1/25", iso: "100")
        var images = Set<Data>()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let contact = UIGraphicsImageRenderer(size: CGSize(width: 1440, height: 1128), format: format).image { renderer in
            UIColor(white: 0.07, alpha: 1).setFill()
            renderer.fill(CGRect(x: 0, y: 0, width: 1440, height: 1128))
            for (i, face) in MarkFont.allCases.enumerated() {
                var mark = old
                mark.font = face
                if let name = face.postScriptName {
                    XCTAssertEqual(face.face(size: 60, model: true).fontName, name)
                }
                let image = CameraMat.sample(fields, mark: mark)
                if let bytes = image.pngData() { images.insert(bytes) }
                let x = CGFloat(i % 3) * 480, y = CGFloat(i / 3) * 376
                UIColor(white: 0.14, alpha: 1).setFill()
                UIBezierPath(roundedRect: CGRect(x: x+10, y: y+10, width: 460, height: 356), cornerRadius: 26).fill()
                (face.rawValue as NSString).draw(at: CGPoint(x: x+40, y: y+36), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 29, weight: .semibold), .foregroundColor: UIColor.white])
                for (row, tint) in [MarkInk.snow, MarkInk.warm, MarkInk.orange].enumerated() {
                    mark.color = tint
                    mark.scale = [1, 1.15, 1.22][row]
                    CameraMat.sample(fields, mark: mark).draw(in: CGRect(x: x+15, y: y+82+CGFloat(row)*89, width: 450, height: 85.5))
                }
            }
        }
        XCTAssertEqual(images.count, 9)
        let a = XCTAttachment(image: contact, quality: .original)
        a.name = "TypefaceSelection"
        a.lifetime = .keepAlways
        add(a)
        var next = old
        next.font = .notes
        next.color = .orange
        next.scale = 1.13
        XCTAssertEqual(try JSONDecoder().decode(CameraMark.self, from: JSONEncoder().encode(next)), next)
        XCTAssertEqual(next.canvas, old.canvas)
        XCTAssertEqual(next.custom, old.custom)
    }

    func testCameraNamesTimesAndUnits() throws {
        let nikon = CaptureFields(tiff: [kCGImagePropertyTIFFModel: "NIKON Z 30"],
                                  exif: [kCGImagePropertyExifFocalLength: 210, kCGImagePropertyExifFNumber: 6,
                                         kCGImagePropertyExifExposureTime: 0.01, kCGImagePropertyExifISOSpeedRatings: [160]])
        XCTAssertEqual(nikon.camera, "Nikon Z 30")
        XCTAssertEqual(nikon.line, "210mm f/6 1/100s ISO160")
        for (input, output) in [("NIKON Z50_2", "Nikon Z 50II"), ("Z50II", "Nikon Z 50II"), ("NIKON Z 6_3", "Nikon Z 6III"),
                                ("NIKON Z 7_2", "Nikon Z 7II"), ("NIKON Z fc", "Nikon Z fc"), ("NIKON D850", "Nikon D850"),
                                ("iPhone 17 Pro", "iPhone 17 Pro"), ("Nikon Z 50II", "Nikon Z 50II"), ("", "")] {
            XCTAssertEqual(CaptureFields.cameraName(input), output)
        }
        let alt = CaptureFields(tiff: [:], exif: [kCGImagePropertyExifISOSpeedRatings: [65535],
                                                   kCGImagePropertyExifISOSpeed: 102400, kCGImagePropertyExifFocalLength: 24.5])
        XCTAssertEqual(alt.line, "24.5mm ISO102400")
        XCTAssertEqual(CaptureFields.seconds(1.0 / 8000), "1/8000")
        XCTAssertEqual(CaptureFields.seconds(0.6), "0.6")
        XCTAssertEqual(CaptureFields.seconds(2.5), "2.5")
        XCTAssertEqual(CaptureFields.seconds(30), "30")
        XCTAssertEqual(CaptureFields.seconds(Double.infinity), "")
        XCTAssertEqual(CaptureFields.seconds(0), "")
        let clean = try CaptureFields(camera: "z50ii", focal: "24 mm", aperture: "ƒ/4,2", shutter: "1/50 s", iso: "ISO 100").validated()
        XCTAssertEqual(clean.line, "24mm f/4.2 1/50s ISO100")
        XCTAssertEqual(CaptureFields(legacyModel: "NIKON Z50_2", settings: "24 mm   ƒ/4.2   1/50 s   ISO 100"), clean)
        XCTAssertThrowsError(try CaptureFields().validated())
        XCTAssertThrowsError(try CaptureFields(shutter: "1/0").validated())
        XCTAssertThrowsError(try CaptureFields(iso: "0").validated())
        XCTAssertThrowsError(try CaptureFields(focal: "-8").validated())
        XCTAssertThrowsError(try CaptureFields(aperture: "2stops").validated())
    }

    func testMetadataIsolationAndOlderIndexes() throws {
        let input = try XCTUnwrap(Demo.Coast.url)
        var user = try Shot.read(input, name: "user.jpg", origin: .phone)
        user.capture = nil
        let old = try JSONEncoder().encode(user)
        let text = String(decoding: old, as: UTF8.self)
        XCTAssertFalse(text.contains("cameraMark"))
        XCTAssertFalse(text.contains("capture"))
        let decoded = try JSONDecoder().decode(Shot.self, from: old)
        XCTAssertTrue(decoded.automaticFields.isEmpty)
        XCTAssertFalse(decoded.sampleFields)
        let demo = try Shot.read(input, name: "demo.jpg", origin: .sample)
        XCTAssertTrue(demo.sampleFields)
        XCTAssertTrue(demo.automaticFields.isNikon)
        let manual = CaptureFields(camera: "Nikon Z 30", iso: "160")
        let copy = Recipe(cameraMark: CameraMark(canvas: .story, custom: manual))
        let target = Recipe(cameraMark: CameraMark(custom: CaptureFields(iso: "800")))
        XCTAssertEqual(target.applying(copy, full: true).cameraMark?.custom?.iso, "800")
        XCTAssertEqual(target.applying(copy, full: true).cameraMark?.canvas, .story)
        XCTAssertNil(decoded.recipe.applying(copy, full: true).cameraMark?.custom)
        XCTAssertEqual(target.applying(copy, full: false), target)
        XCTAssertEqual(try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(copy)), copy)
    }

    func testFrameGeometry() throws {
        let card = MarkLayout(source: CGSize(width: 528, height: 792), shape: .landscape, limit: 0)
        XCTAssertEqual(card.canvas.width, 1264, accuracy: 4)
        XCTAssertEqual(card.photo.midX, card.canvas.width / 2, accuracy: 0.6)
        XCTAssertEqual(card.photo.minY, 53, accuracy: 1)
        for source in [CGSize(width: 3712, height: 5568), CGSize(width: 5568, height: 3712),
                       CGSize(width: 2350, height: 1000), CGSize(width: 1000, height: 2350)] {
            for ratio in MarkCanvas.allCases {
                for limit in [0, 1080, 2048] {
                    let layout = MarkLayout(source: source, shape: ratio, limit: limit)
                    let size = layout.canvas, photo = layout.photo
                    XCTAssertGreaterThan(photo.minX, 0)
                    XCTAssertGreaterThan(photo.minY, 0)
                    XCTAssertLessThan(photo.maxX, size.width)
                    XCTAssertLessThan(photo.maxY + 0.15 * layout.unit, size.height)
                    XCTAssertEqual(photo.width / photo.height, source.width / source.height, accuracy: 0.007)
                    if let r = ratio.ratio { XCTAssertEqual(size.width * CGFloat(r.1), size.height * CGFloat(r.0)) }
                    if limit > 0 { XCTAssertLessThanOrEqual(max(size.width, size.height), CGFloat(limit)) }
                }
            }
        }
    }

    private func keep(_ url: URL, _ name: String) throws {
        let image = try XCTUnwrap(UIImage(contentsOfFile: url.path))
        let attachment = XCTAttachment(image: image, quality: .original)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testRenderedSampleAndFormats() async throws {
        let url = try XCTUnwrap(Demo.Coast.url)
        try FileManager.default.createDirectory(at: Paths.originals, withIntermediateDirectories: true)
        var photo = try await ImportWorker.shared.stage(url, name: "coast.jpg", origin: .sample, date: nil)
        defer { try? FileManager.default.removeItem(at: photo.original) }
        let reference = CaptureFields(camera: "Nikon Z 30", focal: "210", aperture: "6", shutter: "1/100", iso: "160")
        photo.recipe.cameraMark = CameraMark(canvas: .landscape, custom: reference)
        photo.recipe.crop.ratio = .verticalPrint
        photo.recipe.grade.film = .shore
        let engine = RenderEngine.shared
        for kind in [ExportKind.jpg, .png, .heic, .original, .tiff] {
            let file = try Paths.temporary("sample." + kind.ext)
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            do {
                try await engine.export(photo, kind: kind, limit: 1080, quality: 0.97, url: file)
                XCTAssertNotEqual(kind, .tiff)
            } catch {
                guard kind == .tiff, error is Note else { throw error }
                continue
            }
            if kind == .original {
                XCTAssertTrue(FileManager.default.contentsEqual(atPath: url.path, andPath: file.path))
                continue
            }
            let src = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
            let metadata = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])
            XCTAssertEqual(metadata[kCGImagePropertyPixelWidth] as? Int, 1080)
            XCTAssertEqual(metadata[kCGImagePropertyPixelHeight] as? Int, 810)
            XCTAssertNil(metadata[kCGImagePropertyGPSDictionary])
            if kind == .jpg { try keep(file, "Coast-4x3") }
        }
        photo.recipe.cameraMark = CameraMark(canvas: .story)
        let result = try await engine.render(photo, photo.recipe, limit: 1440)
        let example = XCTAttachment(image: result, quality: .original)
        example.name = "Coast-story"
        example.lifetime = .keepAlways
        add(example)
    }

    func testZ50IIMarkWhenProvided() async throws {
        let file = URL.documentsDirectory.appending(path: "FramePortFixtures/DSC_0060_DX_Lossless.NEF")
        guard FileManager.default.fileExists(atPath: file.path) else { throw XCTSkip("缺少 Z50II NEF 样本。") }
        try FileManager.default.createDirectory(at: Paths.originals, withIntermediateDirectories: true)
        var photo = try await ImportWorker.shared.stage(file, name: file.lastPathComponent, origin: .phone, date: nil)
        defer { try? FileManager.default.removeItem(at: photo.original) }
        let fields = photo.automaticFields
        XCTAssertEqual(fields.camera, "Nikon Z 50II")
        XCTAssertEqual(fields.line, "24mm f/4.2 1/50s ISO100")
        photo.recipe.cameraMark = CameraMark()
        photo.recipe.raw.ev = 0.32
        for limit in [0, 1080] {
            let output = try Paths.temporary("real-\(limit).jpg")
            defer { try? FileManager.default.removeItem(at: output.deletingLastPathComponent()) }
            try await RenderEngine.shared.export(photo, kind: .jpg, limit: limit, quality: 0.96, url: output)
            let image = try XCTUnwrap(UIImage(contentsOfFile: output.path))
            print("MARK TEST", fields.camera, fields.line, image.size)
            if limit == 0 {
                XCTAssertGreaterThan(image.size.width, 5568)
                XCTAssertGreaterThan(image.size.height, 3712)
            } else {
                XCTAssertEqual(image.size.width, CGFloat(limit))
                try keep(output, "Z50II-NEF")
            }
        }
        XCTAssertTrue(FileManager.default.contentsEqual(atPath: file.path, andPath: photo.original.path))
    }
}
