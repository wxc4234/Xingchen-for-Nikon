import Foundation
import ImageIO
import UniformTypeIdentifiers
import CryptoKit
import CoreTransferable

struct Note: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

enum Origin: String, Codable {
    case camera = "相机", phone = "本机", sample = "样片"
}

struct Shot: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    let ext: String
    let digest: String
    let origin: Origin
    let date: Date?
    let added: Date
    let model: String
    let lens: String
    let settings: String
    let width: Int
    let height: Int
    let bytes: Int64
    var profile: RAWProfile?
    var recipe = Recipe()
    var favorite = false
    var stars = 0
    var importedFrom: String?
    var capture: CaptureFields?

    var sizeLabel: String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
    var dateLabel: String { (date ?? added).formatted(.dateTime.year().month().day()) }
    var raw: Bool { profile != nil }
    var original: URL { Paths.originals.appendingPathComponent(id.uuidString).appendingPathExtension(ext) }

    static func read(_ url: URL, name: String, origin: Origin, fallbackDate: Date? = nil) throws -> Shot {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source) as String?,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= 65536, h <= 65536, w * h <= 150_000_000 else {
            throw Note("这张图无法读取或尺寸过大。请尝试 JPEG、HEIF 或兼容的 RAW。")
        }
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let capture = CaptureFields(tiff: tiff ?? [:], exif: exif ?? [:])
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy:MM:dd HH:mm:ss"
        let date = (exif?[kCGImagePropertyExifDateTimeOriginal] as? String).flatMap(parser.date(from:))
        let suffix = (name as NSString).pathExtension.lowercased()
        // 系统可能按当前版本提供 RAW + JPEG 的已显影副本。实际类型优先于选择器给的文件名。
        let rawSuffix = ["nef", "nrw", "dng", "arw", "cr2", "cr3", "raf", "rw2", "orf"].contains(suffix)
        let content = UTType(type)
        let isRAW = content?.conforms(to: .rawImage) == true || (rawSuffix && content == .tiff)
        let ext = rawSuffix && isRAW ? suffix : (content?.preferredFilenameExtension ?? "jpg")
        let displayName = rawSuffix && !isRAW ? (name as NSString).deletingPathExtension + "." + ext : name
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var sha = SHA256()
        var count: Int64 = 0
        while let block = try file.read(upToCount: 1_048_576), !block.isEmpty {
            try Task.checkCancellation()
            sha.update(data: block)
            count += Int64(block.count)
        }
        let rotated = (props[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return Shot(id: UUID(), name: String((displayName as NSString).lastPathComponent.prefix(150)), ext: ext,
                    digest: sha.finalize().map { String(format: "%02x", $0) }.joined(), origin: origin,
                    date: date ?? fallbackDate, added: Date(), model: tiff?[kCGImagePropertyTIFFModel] as? String ?? "",
                    lens: exif?[kCGImagePropertyExifLensModel] as? String ?? "", settings: capture.details,
                    width: rotated ? h : w, height: rotated ? w : h, bytes: count,
                    profile: isRAW ? RAWProfile.inspect(url) : nil, capture: capture)
    }
}

enum Paths {
    static let root: URL = {
        #if DEBUG && targetEnvironment(simulator)
        if let testID = ProcessInfo.processInfo.environment["FRAMEPORT_TEST_LIBRARY"], let uuid = UUID(uuidString: testID) {
            return URL.temporaryDirectory.appending(path: uuid.uuidString)
        }
        #endif
        return URL.applicationSupportDirectory.appending(path: "FramePort")
    }()
    static let originals = root.appending(path: "Originals")
    static let cache = URL.cachesDirectory.appending(path: "Transfers")
    static let index = root.appending(path: "library.json")
    static func lut(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString + ".cube") }
    static func temporary(_ name: String) throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent((name as NSString).lastPathComponent)
    }
}

// 系统照片选择器仅保证闭包内文件有效，先复制到应用自己的临时目录。
struct PickedFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let url = try Paths.temporary(received.file.lastPathComponent)
            try FileManager.default.copyItem(at: received.file, to: url)
            return PickedFile(url: url)
        }
        FileRepresentation(importedContentType: .movie) { received in
            let name = received.file.lastPathComponent
            let url = try Paths.temporary(Movie.accepts(name) ? name : "Video.mov")
            try FileManager.default.copyItem(at:received.file,to:url)
            return PickedFile(url:url)
        }
    }
}

enum Demo: String, CaseIterable, Identifiable {
    case Summit = "金山", Portrait = "逆光", Coast = "海风", Night = "夜行"
    var id: String { rawValue }
    var url: URL? { Bundle.main.url(forResource: String(describing: self), withExtension: "jpg") }
}
