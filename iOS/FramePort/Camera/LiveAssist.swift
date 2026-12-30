import UIKit

// Nikon 0x9203 的坐标是大端，取景窗口可因放大而小于整幅画面。
// 仅接受同时匹配实际 JPEG 尺寸和完整窗口边界的已知布局。不能用屏幕像素直接对焦。
struct LiveArea: Equatable, Sendable {
    let full: CGSize
    let window: CGRect

    static func read(_ metadata: Data, jpeg: CGSize) -> LiveArea? {
        let data = [UInt8](metadata.prefix(32))
        func be(_ n: Int) -> Int { Int(data[n])*256+Int(data[n+1]) }
        for i in [0,12] where data.count>=i+16 {
            guard be(i)==Int(jpeg.width), be(i+2)==Int(jpeg.height),
                  jpeg.width>=80, jpeg.height>=80 else { continue }
            let width = be(i+4), height = be(i+6), w = be(i+8), h = be(i+10)
            let x = be(i+12)-w/2, y = be(i+14)-h/2
            guard width>=w, height>=h, w>=32, h>=32, x>=0, y>=0,
                  width<=32768, height<=32768, x+w<=width, y+h<=height,
                  abs(Double(w)/Double(h)/(jpeg.width/jpeg.height)-1)<0.15 else { continue }
            return LiveArea(full:CGSize(width:width,height:height),window:CGRect(x:x,y:y,width:w,height:h))
        }
        return nil
    }

    func parameters(_ point: CGPoint) -> [UInt32]? {
        guard (0...1).contains(point.x), (0...1).contains(point.y) else { return nil }
        return [UInt32(min(window.maxX-1,window.minX+point.x*window.width)),
                UInt32(min(window.maxY-1,window.minY+point.y*window.height))]
    }
}

struct LivePacket: Sendable {
    let jpeg: Data
    let header: Data

    init(_ data: Data) throws {
        guard let start = data.range(of:Data([0xff,0xd8,0xff])),
              let end = data.range(of:Data([0xff,0xd9]),options:.backwards),
              start.lowerBound+5 < end.upperBound else { throw CameraFault.invalid }
        jpeg = data.subdata(in:start.lowerBound..<end.upperBound)
        header = Data(data[..<start.lowerBound].prefix(32))
    }
}

struct CaptureReview: Identifiable {
    let photo: CameraFile
    let image: UIImage
    var id: String { photo.key }
}

extension CameraFile {
    // 先确定最新的一次曝光，再在其 RAW + JPEG 配对中挑缩略图。同秒更早的 JPEG 不能抢占回看。
    static func reviewCandidates(_ files: [CameraFile]) -> [CameraFile] {
        let photos = files.filter { !$0.movie }
        guard let latest = photos.max(by: {
            $0.dateString == $1.dateString ? $0.id < $1.id : $0.dateString < $1.dateString
        }) else { return [] }
        let stem = (latest.name as NSString).deletingPathExtension.lowercased()
        return photos.filter {
            !$0.waitingForSize && $0.dateString == latest.dateString &&
                ($0.name as NSString).deletingPathExtension.lowercased() == stem
        }.sorted {
            $0.raw == $1.raw ? $0.id > $1.id : !$0.raw
        }
    }
}

extension CameraSession {
    func viewfinder() async throws -> LivePacket {
        try await LivePacket(call(0x9203))
    }

    func moveFocus(_ point: CGPoint, area: LiveArea) async throws -> Bool {
        guard let params = area.parameters(point), info?.operations.contains(0x9205)==true else {
            throw CameraFault.unsupported
        }
        _ = try await call(0x9205,params)
        guard info?.operations.contains(0x90c1)==true else { return false }
        _ = try await call(0x90c1)
        return true
    }

    // 只读取快门前后新出现的文件，失败时不能拿相册中的旧照片充当回看。
    func latestPhoto(since before: Set<UInt32>) async throws -> CaptureReview? {
        let fresh = try await handles().filter { !before.contains($0) }.prefix(8)
        var options = [CameraFile]()
        for id in fresh {
            try Task.checkCancellation()
            if let item = try await file(id, includePending: true) { options.append(item) }
        }
        for photo in CameraFile.reviewCandidates(options) {
            try Task.checkCancellation()
            if let data = try? await thumbnail(photo.id), let image = UIImage(data:data) {
                return CaptureReview(photo:photo,image:image)
            }
        }
        return nil
    }
}
