import Foundation
import CryptoKit
import AVFoundation
import ImageIO

// 一份清单、清单摘要及按顺序存储的原件。文件名、绝对路径和压缩包条目都不参与路径解析。
struct ArchiveIndex: Codable, Sendable {
    struct LUT: Codable, Sendable {
        let id: UUID
        let bytes: Int64
        let digest: String
    }
    struct Part: Sendable {
        let id: UUID
        let bytes: Int64
        let digest: String
        let url: URL
    }
    var version = 1
    var album: Album
    var luts: [LUT]

    static func references(in album: Album) -> Set<UUID> {
        Set(album.shots.compactMap(\.recipe.grade.cubeID) + album.looks.compactMap(\.grade.cubeID))
    }

    func parts() throws -> [Part] {
        guard version==1, ArchiveValidation.album(album),
              Self.references(in:album)==Set(luts.map(\.id)),
              luts.allSatisfy({ $0.bytes<=16_777_216 }) else {
            throw Note("图库清单无效或版本不兼容。")
        }
        var parts = album.shots.map { Part(id:$0.id,bytes:$0.bytes,digest:$0.digest,url:$0.original) }
        parts += (album.movies ?? []).map { Part(id:$0.id,bytes:$0.bytes,digest:$0.digest,url:$0.url) }
        parts += luts.map { Part(id:$0.id,bytes:$0.bytes,digest:$0.digest,url:Paths.lut($0.id)) }
        var ids = Set<UUID>()
        for part in parts {
            guard ids.insert(part.id).inserted, part.bytes>0, part.bytes<=1_099_511_627_776,
                  part.digest.utf8.count==64, part.digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
                throw Note("备份包含无效或重复的文件记录。")
            }
        }
        return parts
    }
}

struct StagedLibrary: Sendable {
    let index: ArchiveIndex
    let folder: URL
    func staged(_ file: URL) -> URL { folder.appendingPathComponent(file.lastPathComponent) }
    func discard() { try? FileManager.default.removeItem(at:folder) }
}

actor LibraryArchive {
    static let shared = LibraryArchive()
    private let magic = Data("XINGCHEN-IOS-1\n".utf8)
    private let limit = 64*1024*1024
    typealias Progress = @Sendable (String) -> Void

    private func length(_ file: URL) throws -> Int64 {
        let info = try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard info.isRegularFile == true,info.isSymbolicLink != true,let n = info.fileSize,n>0 else {
            throw Note("原件无法读取，请检查文件。")
        }
        return Int64(n)
    }

    private func header(_ album: Album) throws -> ArchiveIndex {
        var luts = [ArchiveIndex.LUT]()
        for id in ArchiveIndex.references(in:album) {
            let url = Paths.lut(id)
            let bytes = try length(url)
            _ = try Cube(file:url)
            let input = try FileHandle(forReadingFrom:url)
            defer { try? input.close() }
            let digest = try MediaStream.copy(input,to:nil,bytes:bytes)
            luts.append(.init(id:id,bytes:bytes,digest:digest))
        }
        return ArchiveIndex(album:album,luts:luts)
    }

    private func space(_ amount: Int64,_ directory: URL) throws {
        let values = try directory.resourceValues(forKeys:[.volumeAvailableCapacityKey])
        if let available = values.volumeAvailableCapacity, Int64(available)<amount {
            throw Note("本机剩余空间不足，需要约 "+ByteCountFormatter.string(fromByteCount:amount,countStyle:.file)+"。")
        }
    }

    private func transfer(_ input: FileHandle, _ output: FileHandle, part: ArchiveIndex.Part,
                          label: String, report: Progress) throws {
        var last = -1
        let digest = try MediaStream.copy(input,to:output,bytes:part.bytes) { n in
            let percent = Int(n*100/part.bytes)
            if percent != last { report("\(label)  ·  \(percent)%");last=percent }
        }
        guard digest==part.digest else { throw Note("原件校验未通过，已停止处理。") }
    }

    func write(_ album: Album, report: Progress = { _ in }) throws -> URL {
        try Task.checkCancellation()
        let index = try header(album)
        let parts = try index.parts()
        let data = try JSONEncoder().encode(index)
        guard data.count<=limit else { throw Note("编辑记录超过 64 MB，请分批导出成片或原件。") }
        let url = try Paths.temporary("星辰-iOS-\(Int(Date().timeIntervalSince1970)).starbackup")
        var keep = false
        defer { if !keep { try? FileManager.default.removeItem(at:url.deletingLastPathComponent()) } }
        let size = parts.reduce(Int64(data.count+magic.count+40)) { $0+$1.bytes }
        try space(size,url.deletingLastPathComponent())
        let output = try MediaStream.newFile(url)
        defer { try? output.close() }
        var count = UInt64(data.count).bigEndian
        try output.write(contentsOf:magic)
        try output.write(contentsOf:withUnsafeBytes(of:&count) { Data($0) })
        try output.write(contentsOf:Data(SHA256.hash(data:data)))
        try output.write(contentsOf:data)
        for (i,part) in parts.enumerated() {
            try Task.checkCancellation()
            guard try length(part.url)==part.bytes else { throw Note("原件已变化，请检查后重新备份。") }
            let input = try FileHandle(forReadingFrom:part.url)
            defer { try? input.close() }
            try transfer(input,output,part:part,label:"备份 \(i+1) / \(parts.count)",report:report)
        }
        try Task.checkCancellation()
        try output.synchronize()
        try output.close()
        guard try length(url)==size else { throw Note("备份写入不完整。") }
        keep = true
        return url
    }

    private func read(_ file: FileHandle,_ length: Int) throws -> Data {
        var result = Data()
        while result.count<length {
            try Task.checkCancellation()
            guard let piece = try file.read(upToCount:min(MediaStream.block,length-result.count)),!piece.isEmpty else {
                throw Note("备份内容不完整。")
            }
            result.append(piece)
        }
        return result
    }

    func unpack(_ url: URL, report: Progress = { _ in }) async throws -> StagedLibrary {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let input = try FileHandle(forReadingFrom:url)
        defer { try? input.close() }
        guard try read(input,magic.count)==magic else { throw Note("请选择星辰 iOS 版创建的图库备份。") }
        let count = try read(input,8).reduce(UInt64(0)) { ($0<<8) | UInt64($1) }
        guard count>0,count<=UInt64(limit) else { throw Note("备份清单大小不正确。") }
        let expected = try read(input,32)
        let data = try read(input,Int(count))
        guard Data(SHA256.hash(data:data))==expected else { throw Note("备份清单校验失败。") }
        let index = try JSONDecoder().decode(ArchiveIndex.self,from:data)
        let parts = try index.parts()
        let bytes = parts.reduce(Int64(0)) { $0+$1.bytes }
        guard try length(url)==bytes+Int64(magic.count+40+data.count) else { throw Note("备份长度不匹配。") }
        try space(bytes+Int64(data.count),Paths.root)
        let folder = try Paths.temporary("stage").deletingLastPathComponent()
        let stage = StagedLibrary(index:index,folder:folder)
        var keep = false
        defer { if !keep { stage.discard() } }
        for (i,part) in parts.enumerated() {
            try Task.checkCancellation()
            let target = stage.staged(part.url)
            let output = try MediaStream.newFile(target)
            defer { try? output.close() }
            try transfer(input,output,part:part,label:"校验 \(i+1) / \(parts.count)",report:report)
            try output.close()
        }
        guard try input.read(upToCount:1)?.isEmpty != false else { throw Note("备份存在多余数据。") }
        for lut in index.luts {
            try Task.checkCancellation()
            let destination = Paths.lut(lut.id)
            _ = try Cube(file:stage.staged(destination))
            if FileManager.default.fileExists(atPath:destination.path) {
                let current = try FileHandle(forReadingFrom:destination)
                defer { try? current.close() }
                guard try length(destination)==lut.bytes,
                      try MediaStream.copy(current,to:nil,bytes:lut.bytes)==lut.digest else {
                    throw Note("本机已有内容不同的同标识 LUT，未覆盖。")
                }
            }
        }
        for p in index.album.shots {
            try Task.checkCancellation()
            guard let source = CGImageSourceCreateWithURL(stage.staged(p.original) as CFURL,nil),
                  let info = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
                  let w = info[kCGImagePropertyPixelWidth] as? Int,let h = info[kCGImagePropertyPixelHeight] as? Int,
                  (w==p.width && h==p.height || w==p.height && h==p.width) else {
                throw Note("备份的照片数据无效。")
            }
        }
        for movie in index.album.movies ?? [] {
            try Task.checkCancellation()
            let asset = AVURLAsset(url:stage.staged(movie.url))
            let duration = try await asset.load(.duration).seconds
            guard duration.isFinite,duration>0,abs(duration-movie.seconds)<1,
                  try await !asset.loadTracks(withMediaType:.video).isEmpty else {
                throw Note("备份的视频数据无效。")
            }
        }
        try Task.checkCancellation()
        keep=true
        return stage
    }
}
