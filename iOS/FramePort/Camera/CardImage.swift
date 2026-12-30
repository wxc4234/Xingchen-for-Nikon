import Foundation
import ImageIO
import UIKit

// NEF 是 TIFF 容器。只查看有界的目录和显式标注的 JPEG，绝不按压缩 RAW 像素中的偶然字节拉取数据。
struct NEFIndex {
    static let headerSize = 256 * 1024
    let orientation: Int
    let pictures: [Range<Int>]

    init?(_ header: Data, size: Int) {
        let bytes = [UInt8](header.prefix(Self.headerSize))
        guard bytes.count >= 8, size >= bytes.count else { return nil }
        let le = bytes[0] == 73 && bytes[1] == 73
        guard le || (bytes[0] == 77 && bytes[1] == 77) else { return nil }
        func short(_ i: Int) -> Int {
            let a = Int(bytes[i]), b = Int(bytes[i + 1])
            return le ? a + (b << 8) : (a << 8) + b
        }
        func long(_ i: Int) -> Int {
            le ? short(i) + (short(i + 2) << 16) : (short(i) << 16) + short(i + 2)
        }
        guard short(2) == 42 else { return nil }
        var pending = [long(4)]
        var seen = Set<Int>(), images = Set<Range<Int>>()
        var angle: Int?
        while let base = pending.popLast(), seen.count < 24 {
            guard base >= 8, base + 2 <= bytes.count, seen.insert(base).inserted else { continue }
            let count = short(base)
            guard count <= 512, base + 2 + 12 * count <= bytes.count else { continue }
            var start = 0, length = 0, jpeg = true
            for n in 0..<count {
                let i = base + 2 + 12 * n
                let tag = short(i), type = short(i + 2), total = long(i + 4)
                guard type == 4 || type == 3 || type == 13 else { continue }
                let value = type == 3 ? short(i + 8) : long(i + 8)
                if tag == 0x014A, type != 3, (1...24).contains(total), pending.count + total <= 48 {
                    if total == 1 { pending.append(value) }
                    else if value >= 8, value + 4 * total <= bytes.count {
                        for j in 0..<total { pending.append(long(value + 4 * j)) }
                    }
                }
                guard total == 1 else { continue }
                switch tag {
                case 0x0112: if angle == nil, (1...8).contains(value) { angle = value }
                case 0x0103: jpeg = value == 6 || value == 7
                case 0x0201: start = value
                case 0x0202: length = value
                default: break
                }
            }
            guard jpeg, start >= 8, (4096...24 * 1024 * 1024).contains(length), start + length <= size else { continue }
            images.insert(start..<(start + length))
        }
        orientation = angle ?? 1
        pictures = images.sorted { $0.count < $1.count }
    }

    // 部分 Z 系列机身还在 MakerNote 内提供中等尺寸 JPEG。仅在已读的头部内寻找，避免为网格逐张读取原片。
    func gridImage(_ bytes: Data) -> Data? {
        var rest = bytes.startIndex..<min(bytes.endIndex, bytes.startIndex + Self.headerSize)
        let start = Data([0xff, 0xd8, 0xff]), end = Data([0xff, 0xd9])
        for _ in 0..<12 {
            guard let soi = bytes.range(of: start, in: rest),
                  let eoi = bytes.range(of: end, in: soi.upperBound..<rest.upperBound) else { break }
            rest = soi.upperBound..<rest.upperBound
            guard eoi.upperBound - soi.lowerBound > 5000 else { continue }
            let jpeg = bytes.subdata(in: soi.lowerBound..<eoi.upperBound)
            guard let card = CardPicture(bytes: jpeg, kind: .grid, orientation: orientation),
                  card.side >= 400, let image = card.decoded(maxSide: 640) else { continue }
            return image.jpegData(compressionQuality: 0.89)
        }
        return nil
    }
}

final class CardPicture: Sendable {
    enum Kind: Sendable { case grid, embedded, large, original, local, edited }
    let bytes: Data
    let kind: Kind
    let side: Int
    let orientation: Int
    let finer: Bool

    init?(bytes: Data, kind: Kind, orientation: Int = 1, finer: Bool = false) {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = properties[kCGImagePropertyPixelWidth] as? Int,
              let h = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...65536).contains(w), (1...65536).contains(h), w * h <= 150_000_000 else { return nil }
        self.bytes = bytes
        self.kind = kind
        self.orientation = orientation
        self.side = max(w, h)
        self.finer = finer
    }

    func decoded(maxSide: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
        let embedded = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])?[kCGImagePropertyOrientation] as? Int ?? 1
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: min(maxSide, side)
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else { return nil }
        // TIFF 方向有时只在 NEF 的根目录上，JPEG 内已有的 EXIF 方向交给 ImageIO 处理一次。
        let angles: [Int: UIImage.Orientation] = [2: .upMirrored, 3: .down, 4: .downMirrored, 5: .leftMirrored,
                                                  6: .right, 7: .rightMirrored, 8: .left]
        return UIImage(cgImage: cg, scale: 1, orientation: embedded == 1 ? angles[orientation] ?? .up : .up)
    }
}

struct CardDetail {
    let image: UIImage
    let kind: CardPicture.Kind
    let finer: Bool

    var label: String {
        let source: String
        switch kind {
        case .original: source = "原片预览"
        case .embedded: source = "机内预览"
        case .large: source = "相机预览"
        case .local: source = "图库原片"
        case .edited: source = "调整后预览"
        case .grid: source = "缩略图"
        }
        return "\(source) · \(Int(image.size.width)) × \(Int(image.size.height))"
    }
}

// 缓存归当前 PTP 会话所有。换卡、断开相机后，下一条会话不能复用这批字节。
final class CardPictureCache {
    let images = NSCache<NSString, CardPicture>()
    let grids = NSCache<NSString, NSData>()
    let indexes = NSCache<NSString, Index>()
    final class Index: NSObject {
        let value: NEFIndex
        init(_ value: NEFIndex) { self.value = value }
    }
    init() {
        images.totalCostLimit = 36 * 1024 * 1024
        images.countLimit = 10
        grids.totalCostLimit = 16 * 1024 * 1024
        grids.countLimit = 120
        indexes.countLimit = 240
    }
}

extension CameraSession {
    func releasePreviews() {
        cardCache.images.removeAllObjects()
        cardCache.grids.removeAllObjects()
        cardCache.indexes.removeAllObjects()
    }

    // 分段预览只读对象的一部分。翻页时放弃后续分段，已发的事务由 call 完整读完。
    private func region(_ entry: CameraFile, _ range: Range<Int>) async throws -> Data {
        guard range.lowerBound >= 0, range.upperBound <= Int(entry.size), range.count <= 48 * 1024 * 1024 else {
            throw CameraFault.oversized
        }
        var result = Data()
        var offset = range.lowerBound
        while offset < range.upperBound {
            try Task.checkCancellation()
            let amount = min(1024 * 1024, range.upperBound - offset)
            let part = try await readData(0x101B, [entry.id, UInt32(offset), UInt32(amount)], limit: amount)
            guard !part.isEmpty, part.count <= amount else { throw CameraFault.invalid }
            result.append(part)
            offset += part.count
        }
        return result
    }

    private func index(_ entry: CameraFile) async throws -> NEFIndex? {
        let key = entry.key as NSString
        if let hit = cardCache.indexes.object(forKey: key) { return hit.value }
        guard entry.raw, info?.operations.contains(0x101B) == true else { return nil }
        let bytes = try await region(entry, 0..<min(NEFIndex.headerSize, Int(entry.size)))
        guard let index = NEFIndex(bytes, size: Int(entry.size)) else { return nil }
        cardCache.indexes.setObject(.init(index), forKey: key)
        if let grid = index.gridImage(bytes) {
            cardCache.grids.setObject(grid as NSData, forKey: key, cost: grid.count)
        }
        return index
    }

    private func largeThumbnail(_ entry: CameraFile) async throws -> CardPicture? {
        guard info?.operations.contains(0x90C4) == true else { return nil }
        let bytes = try await readData(0x90C4, [entry.id], limit: 12 * 1024 * 1024)
        return CardPicture(bytes: bytes, kind: .large)
    }

    func gridPhoto(_ entry: CameraFile) async throws -> Data? {
        let key = entry.key as NSString
        if let hit = cardCache.grids.object(forKey: key) { return hit as Data }
        let current = entry.thumb.flatMap { CardPicture(bytes: $0, kind: .grid) }?.side ?? 0
        if current >= 480 { return entry.thumb }
        if entry.raw {
            do { _ = try await index(entry) } catch CameraFault.response {}
            if let hit = cardCache.grids.object(forKey: key) { return hit as Data }
        }
        do {
            if let large = try await largeThumbnail(entry), large.side > current, let picture = large.decoded(maxSide: 640),
               let data = picture.jpegData(compressionQuality: 0.89) {
                cardCache.grids.setObject(data as NSData, forKey: key, cost: data.count)
                if large.side >= 1280, cardCache.images.object(forKey: key) == nil {
                    cardCache.images.setObject(large, forKey: key, cost: large.bytes.count)
                }
                return data
            }
        } catch CameraFault.response {}
        if let thumb = entry.thumb { return thumb }
        return try await thumbnail(entry.id)
    }

    private func embedded(_ entry: CameraFile, fine: Bool) async throws -> CardPicture? {
        guard let index = try await index(entry) else { return nil }
        let choices = index.pictures.filter { $0.count >= 32_768 }
        // 优先中图，只有放大看细节时才取更大的 JPEG。图像像素不足时继续挑下一张。
        for range in fine ? choices.reversed().map({ $0 }) : choices {
            let bytes = try await region(entry, range)
            guard bytes.starts(with: [0xFF, 0xD8, 0xFF]),
                  let pic = CardPicture(bytes: bytes, kind: .embedded, orientation: index.orientation,
                                        finer: !fine && range != choices.last),
                  pic.side >= 1200 || (range == choices.last && pic.side >= 640) else { continue }
            return pic
        }
        return nil
    }

    private func original(_ entry: CameraFile) async throws -> CardPicture? {
        let size = Int(entry.size)
        guard size <= 48 * 1024 * 1024 else { throw Note("原片较大，请传入图库后查看。") }
        var data: Data?
        if info?.operations.contains(0x101B) == true {
            do { data = try await region(entry, 0..<size) }
            catch CameraFault.response(let code) where code == 0x2005 || code == 0x201D {}
        }
        if data == nil && info?.operations.contains(0x1009) == true {
            data = try await readData(0x1009, [entry.id], limit: size)
        }
        guard let bytes = data, bytes.count == size else { return nil }
        return CardPicture(bytes: bytes, kind: .original)
    }

    func picture(_ entry: CameraFile, fine: Bool = false) async throws -> CardDetail {
        let key = entry.key as NSString
        let edge = fine ? 6000 : 2560
        func display(_ picture: CardPicture) -> CardDetail? {
            guard let image = picture.decoded(maxSide: edge) else { return nil }
            return CardDetail(image: image, kind: picture.kind, finer: !fine && (picture.finer || picture.side > edge || picture.kind == .large))
        }
        let cached = cardCache.images.object(forKey: key)
        if let cached, !fine || (!cached.finer && cached.kind != .large), let detail = display(cached) { return detail }
        guard try await file(entry.id)?.key == entry.key else { throw Note("照片已变化，请刷新相册。") }
        var best: CardPicture?
        if entry.raw {
            do { best = try await embedded(entry, fine: fine) } catch CameraFault.response {}
        }
        if best == nil, !fine {
            do {
                if let large = try await largeThumbnail(entry), large.side >= 1280 { best = large }
            } catch CameraFault.response {}
        }
        if best == nil, fine || entry.size <= 32 * 1024 * 1024 {
            best = try await original(entry)
        }
        try Task.checkCancellation()
        guard let best, let detail = display(best) else {
            throw Note("相机没有提供可用的大图，可尝试读取原片。")
        }
        cardCache.images.setObject(best, forKey: key, cost: best.bytes.count)
        if let small = best.decoded(maxSide: 640)?.jpegData(compressionQuality: 0.9) {
            cardCache.grids.setObject(small as NSData, forKey: key, cost: small.count)
        }
        return detail
    }
}
