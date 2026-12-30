import SwiftUI
import AVKit
import Photos
import CryptoKit
import Darwin
import UniformTypeIdentifiers

// 视频与照片分开索引。原件按随机标识存放，名称仅用于显示和导出。
struct Movie: Codable, Identifiable, Sendable, Equatable {
    let id: UUID
    let name: String
    let ext: String
    let bytes: Int64
    let digest: String
    let added: Date
    let seconds: Double
    var importedFrom: String?
    var url: URL { Paths.originals.appendingPathComponent(id.uuidString).appendingPathExtension(ext) }
    static func accepts(_ name: String) -> Bool {
        ["mp4","mov","m4v"].contains((name as NSString).pathExtension.lowercased())
    }
    var label: String {
        let t = max(0,Int(seconds))
        return String(format:"%d:%02d",t/60,t%60)+"  ·  "+ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file)
    }
}

// 导入、备份与恢复共享有界文件流。按块校验，不将大视频整体放进内存。
enum MediaStream {
    static let block = 1024 * 1024
    @discardableResult
    static func copy(_ input: FileHandle, to output: FileHandle?, bytes: Int64,
                     report: (Int64)->Void = { _ in }) throws -> String {
        var sha = SHA256()
        var count: Int64 = 0
        while count<bytes {
            try Task.checkCancellation()
            let length = Int(min(Int64(block),bytes-count))
            guard let data = try input.read(upToCount:length), !data.isEmpty else { throw Note("文件不完整") }
            sha.update(data:data)
            try output?.write(contentsOf:data)
            count += Int64(data.count)
            report(count)
        }
        guard count==bytes else { throw Note("文件长度不符") }
        return sha.finalize().map { String(format:"%02x",$0) }.joined()
    }

    static func newFile(_ url: URL) throws -> FileHandle {
        guard !FileManager.default.fileExists(atPath:url.path),
              FileManager.default.createFile(atPath:url.path,contents:nil,attributes:[.protectionKey:FileProtectionType.complete]) else {
            throw Note("无法创建文件，请检查剩余空间")
        }
        return try FileHandle(forWritingTo:url)
    }
}

extension ImportWorker {
    func stageVideo(_ url: URL, name: String, key: String?, downloaded: Bool) async throws -> Movie {
        let ext = (name as NSString).pathExtension.lowercased()
        guard Movie.accepts(name) else { throw Note("请选择 MOV、MP4 或 M4V 视频。") }
        let file = try FileHandle(forReadingFrom:url)
        defer { try? file.close() }
        let length = try file.seekToEnd()
        guard length>0,length<=UInt64(Int64.max) else { throw Note("视频文件无效") }
        try file.seek(toOffset:0)
        let id = UUID()
        let target = Paths.originals.appendingPathComponent(id.uuidString).appendingPathExtension(ext)
        // 只对相机写入的私有临时文件尝试写时复制。校验与入库失败时原下载仍可继续。
        try Task.checkCancellation()
        let cloned = downloaded && target.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return fclonefileat(file.fileDescriptor,AT_FDCWD,path,0) == 0
        }
        var complete = false
        var created = cloned
        defer { if created && !complete { try? FileManager.default.removeItem(at:target) } }
        let digest: String
        if cloned {
            try FileManager.default.setAttributes([.protectionKey:FileProtectionType.complete],ofItemAtPath:target.path)
            let copy = try FileHandle(forReadingFrom:target)
            defer { try? copy.close() }
            digest = try MediaStream.copy(copy,to:nil,bytes:Int64(length))
        } else {
            let output = try MediaStream.newFile(target)
            created = true
            defer { try? output.close() }
            digest = try MediaStream.copy(file,to:output,bytes:Int64(length))
            try output.close()
        }
        let asset = AVURLAsset(url:target)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration>0, duration<1e9, try await !asset.loadTracks(withMediaType:.video).isEmpty else {
            throw Note("视频无有效画面，已跳过。")
        }
        try Task.checkCancellation()
        complete = true
        let clean = String(((name as NSString).lastPathComponent as NSString).deletingPathExtension.prefix(138))
        return Movie(id:id,name:clean+"."+ext,ext:ext,bytes:Int64(length),digest:digest,added:Date(),seconds:duration,importedFrom:key)
    }
}

struct MovieLibrary: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var routes: Routes
    @Environment(\.dismiss) private var dismiss
    @State private var showing: Movie?
    @State private var removing: Movie?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                if library.movies.isEmpty {
                    EmptyPanel(symbol:"film",title:"视频原件",message:"从系统照片、文件或相机导入 MOV、MP4 和 M4V。可回放、分享或另存到系统照片。",
                               actionTitle:"导入") { dismiss(); routes.showSources = true }
                } else {
                    List(library.movies) { movie in
                        Button { showing = movie } label: {
                            HStack(spacing:12) {
                                MoviePoster(movie:movie).frame(width:94,height:76).clipShape(RoundedRectangle(cornerRadius:9))
                                VStack(alignment:.leading,spacing:7) {
                                    Text(movie.name).font(.subheadline.weight(.medium)).lineLimit(2).truncationMode(.middle)
                                    Text(movie.label).smallCaption()
                                }
                                Spacer(minLength:0)
                                Image(systemName:"play.circle").font(.title2).foregroundStyle(Color.gold)
                            }
                        }.foregroundStyle(.white)
                            .swipeActions {
                                Button("移除",role:.destructive) { removing = movie }
                            }
                    }.listStyle(.plain)
                }
            }
            .navigationTitle("视频 · \(library.movies.count)").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
            .sheet(item:$showing) { movie in MoviePlayer(movie:movie) }
            .confirmationDialog("从星辰移除这份视频原件？相机与系统照片不受影响。",isPresented:.showing($removing),titleVisibility:.visible) {
                Button("移除视频",role:.destructive) {
                    if let movie = removing {
                        do { try library.removeMovie(movie) }
                        catch { self.error = error.localizedDescription }
                    }
                }
            }
            .alert("视频",isPresented:.showing($error)) { Button("好") {} } message: { Text(error ?? "") }
        }.preferredColorScheme(.dark)
    }
}

private struct MoviePoster: View {
    let movie: Movie
    @State private var frame: UIImage?
    var body: some View {
        ZStack {
            Color.tile
            if let frame { Image(uiImage:frame).resizable().scaledToFit() }
            else { Image(systemName:"film") }
        }.task(id:movie.id) {
            let generator = AVAssetImageGenerator(asset:AVURLAsset(url:movie.url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width:360,height:360)
            if let result = try? await generator.image(at:.zero) { frame = UIImage(cgImage:result.image) }
        }
    }
}

private struct MoviePlayer: View {
    let movie: Movie
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var message: String?
    @State private var saving = false
    @State private var unsupported = false

    var body: some View {
        NavigationStack {
            VStack(spacing:16) {
                if unsupported {
                    Text("本机无法播放该视频编码，仍可导出原件。").padding()
                } else { VideoPlayer(player:player) }
                Text(movie.label).smallCaption()
                HStack(spacing:26) {
                    ShareLink(item:movie.url) { Label("分享原件",systemImage:"square.and.arrow.up") }
                    Button("存入系统照片") { save() }.disabled(saving)
                }.font(.subheadline.weight(.medium)).padding(.bottom,22)
            }
            .navigationTitle(movie.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
            .alert("视频",isPresented:.showing($message)) { Button("好") {} } message: { Text(message ?? "") }
            .task {
                guard (try? await AVURLAsset(url:movie.url).load(.isPlayable)) == true else { unsupported = true;return }
                player = AVPlayer(url:movie.url)
            }.onDisappear { player?.pause() }
        }
    }

    private func save() {
        saving = true
        Task {
            defer { saving=false }
            let granted = await PHPhotoLibrary.requestAuthorization(for:.addOnly)
            guard granted == .authorized || granted == .limited else { message = "请在系统设置里允许添加照片。";return }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    let options = PHAssetResourceCreationOptions()
                    options.originalFilename = movie.name
                    PHAssetCreationRequest.forAsset().addResource(with:.video,fileURL:movie.url,options:options)
                }
                message = "已存入系统照片"
            } catch { message = error.localizedDescription }
        }
    }
}
