import SwiftUI
import UniformTypeIdentifiers

private struct Usage: Sendable {
    struct Entry: Identifiable, Sendable {
        let id: UUID
        let name: String
        let bytes: Int64
        let movie: Bool
    }
    var photos: Int64 = 0, videos: Int64 = 0, records: Int64 = 0, pending: Int64 = 0
    var available: Int64?
    var largest: [Entry] = []
    var total: Int64 { photos + videos + records + pending }

    static func read(_ photos: [Shot],_ movies: [Movie]) -> Self {
        let fm = FileManager.default
        func size(_ url: URL) -> Int64 {
            Int64((try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0)
        }
        func files(_ dir: URL) -> [URL] {
            (try? fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:[.fileSizeKey])) ?? []
        }
        var value = Usage()
        for photo in photos {
            let bytes = size(photo.original)
            value.photos += bytes
            value.largest.append(.init(id:photo.id,name:photo.name,bytes:bytes,movie:false))
        }
        for movie in movies {
            let bytes = size(movie.url)
            value.videos += bytes
            value.largest.append(.init(id:movie.id,name:movie.name,bytes:bytes,movie:true))
        }
        value.largest = Array(value.largest.sorted { $0.bytes>$1.bytes }.prefix(10))
        value.records = files(Paths.root).filter { $0.pathExtension=="cube" || $0==Paths.index }
            .reduce(0) { $0+size($1) }
        value.pending = files(Paths.cache).filter { $0.lastPathComponent.contains(".part.") }
            .reduce(0) { $0+size($1) }
        if let free = try? Paths.root.resourceValues(forKeys:[.volumeAvailableCapacityKey]).volumeAvailableCapacity {
            value.available = Int64(free)
        }
        return value
    }
}

struct StorageView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var camera: CameraStore
    @Environment(\.dismiss) private var dismiss
    @State private var usage: Usage?
    @State private var progress: String?
    @State private var job: Task<Void,Never>?
    @State private var runID: UUID?
    @State private var message: String?
    @State private var confirmRestore = false
    @State private var importing = false
    @State private var exporting = false
    @State private var exported = false
    @State private var backup: URL?
    @State private var removing: Usage.Entry?

    private func bytes(_ n: Int64) -> String {
        n==0 ? "0 KB" : ByteCountFormatter.string(fromByteCount:n,countStyle:.file)
    }
    private func refresh() async {
        let photos = library.shots, movies = library.movies
        usage = await Task.detached(priority:.utility) { Usage.read(photos,movies) }.value
    }

    var body: some View {
        NavigationStack {
            List {
                if let value = usage { summary(value) }
                else { ProgressView("统计图库用量…") }
                Section {
                    Button { start(nil) } label: { Label("创建图库备份",systemImage:"externaldrive.badge.plus") }
                    Button { confirmRestore = true } label: { Label("从备份恢复",systemImage:"arrow.counterclockwise") }
                    if exported {
                        Label("图库备份已导出",systemImage:"checkmark.circle.fill")
                            .foregroundStyle(.green).font(.footnote)
                    }
                } header: { Text("图库备份") } footer: {
                    Text("含照片和视频原件、评级、编辑记录、预设、个人滤镜及引用的 LUT。备份未加密，请保存在可信位置。仅限星辰 iOS 版恢复。")
                }
                if let value = usage,!value.largest.isEmpty { files(value) }
            }
            .refreshable { await refresh() }
            .disabled(progress != nil)
            .navigationTitle("空间与备份").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() }.disabled(progress != nil) }
            .overlay {
                if let progress {
                    ZStack {
                        Color.black.opacity(0.6).ignoresSafeArea()
                        VStack(spacing:18) {
                            ProgressView()
                            Text(progress).monospacedDigit()
                            Button("停止") { job?.cancel() }
                        }.padding(24).panel()
                    }
                }
            }
            .interactiveDismissDisabled(progress != nil)
            .alert("空间与备份",isPresented:.showing($message)) { Button("好") {} } message: { Text(message ?? "") }
            .confirmationDialog("将校验整份备份并合并到本机图库。重复的原件和同名滤镜会跳过，现有编辑保留。",isPresented:$confirmRestore,titleVisibility:.visible) {
                Button("选择备份文件") { importing = true }
            }
            .fileImporter(isPresented:$importing,allowedContentTypes:[.data]) { result in
                do { start(try result.get()) }
                catch { message = error.localizedDescription }
            }
            .sheet(isPresented:$exporting,onDismiss:clearBackup) {
                if let backup {
                    BackupDestination(file:backup) { ok in exported = ok;exporting = false }
                }
            }
            .task { await refresh() }
        }
    }

    private func summary(_ value: Usage) -> some View {
        Section {
            VStack(alignment:.leading,spacing:10) {
                HStack(alignment:.lastTextBaseline) {
                    Text(bytes(value.total)).font(.title2.bold()).monospacedDigit()
                    Spacer()
                    if let free = value.available { Text("本机可用 "+bytes(free)).smallCaption() }
                }
                GeometryReader { geometry in
                    let amounts = [value.photos,value.videos,value.records,value.pending]
                    HStack(spacing:0) {
                        ForEach(0..<4,id:\.self) { i in
                            let fraction = CGFloat(amounts[i])/CGFloat(max(1,value.total))
                            [Color.gold,.teal,.indigo,.gray][i].frame(width:geometry.size.width*fraction)
                        }
                    }.background(Color.tile)
                }.frame(height:9).clipShape(Capsule())
                stat("照片原件 · \(library.shots.count)",value.photos,.gold)
                stat("视频原件 · \(library.movies.count)",value.videos,.teal)
                stat("图库索引与 LUT",value.records,.indigo)
                stat("未完成传输",value.pending,.gray)
            }.padding(.vertical,5)
            Button("释放预览缓存") {
                Task {
                    await RenderEngine.shared.releasePreviews()
                    await camera.releasePreviews()
                    message = "已释放可重建的预览内存。原件、编辑记录和断点续传文件均已保留。"
                }
            }
        } header: { Text("本机图库占用") }
    }

    private func stat(_ title: String,_ count: Int64,_ color: Color) -> some View {
        HStack {
            Circle().fill(color).frame(width:9,height:9)
            Text(title)
            Spacer()
            Text(bytes(count)).monospacedDigit().foregroundStyle(.secondary)
        }.font(.subheadline)
    }

    private func files(_ value: Usage) -> some View {
        Section {
            ForEach(value.largest) { file in
                HStack(spacing:12) {
                    Image(systemName:file.movie ? "film" : "photo").foregroundStyle(Color.gold)
                    VStack(alignment:.leading,spacing:5) {
                        Text(file.name).lineLimit(1).truncationMode(.middle)
                        Text(bytes(file.bytes)).smallCaption()
                    }
                    Spacer()
                    Button("移除",role:.destructive) { removing = file }.buttonStyle(.borderless)
                }
            }
        } header: { Text("较大文件 · 前 \(value.largest.count) 项") }
        .confirmationDialog("从星辰移除「\(removing?.name ?? "")」和它的编辑记录？请先确认已另存原件。",isPresented:.showing($removing),titleVisibility:.visible) {
            Button("从图库移除",role:.destructive) {
                guard let file = removing else { return }
                do {
                    if file.movie {
                        if let movie = library.movies.first(where:{ $0.id==file.id }) { try library.removeMovie(movie) }
                    } else { try library.remove([file.id]) }
                    Task { await refresh() }
                } catch { message = error.localizedDescription }
            }
        }
    }

    private func start(_ restore: URL?) {
        guard job==nil else { return }
        let id = UUID()
        runID = id
        progress = restore==nil ? "准备备份…" : "检查备份…"
        let report: LibraryArchive.Progress = { text in
            Task { @MainActor in if runID == id { progress = text } }
        }
        job = Task {
            defer { runID = nil;job = nil;progress = nil }
            do {
                let snapshot = try library.snapshot()
                if let restore {
                    let stage = try await LibraryArchive.shared.unpack(restore,report:report)
                    defer { stage.discard() }
                    message = try library.merge(stage)
                    await refresh()
                } else {
                    let file = try await LibraryArchive.shared.write(snapshot,report:report)
                    if Task.isCancelled {
                        try? FileManager.default.removeItem(at:file.deletingLastPathComponent())
                        throw CancellationError()
                    }
                    exported = false
                    backup = file
                    exporting = true
                }
            } catch is CancellationError { message = "已停止，图库未变更。" }
            catch { message = error.localizedDescription }
        }
    }
    private func clearBackup() {
        if let backup { try? FileManager.default.removeItem(at:backup.deletingLastPathComponent()) }
        backup = nil

    }
}

private struct BackupDestination: UIViewControllerRepresentable {
    let file: URL
    let completion: (Bool)->Void
    final class Coordinator: NSObject,UIDocumentPickerDelegate {
        let completion: (Bool)->Void
        init(_ completion: @escaping (Bool)->Void) { self.completion = completion }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { completion(false) }
        func documentPicker(_ controller: UIDocumentPickerViewController,didPickDocumentsAt urls: [URL]) { completion(!urls.isEmpty) }
    }
    func makeCoordinator() -> Coordinator { Coordinator(completion) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting:[file],asCopy:true)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ picker: UIDocumentPickerViewController,context: Context) {}
}
