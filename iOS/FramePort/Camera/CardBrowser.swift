import SwiftUI

// 格式、搜索和「未传入」只改变可见范围。单次全选也只作用于当前筛选。
struct CardSelection {
    let files: [CameraFile]
    let visibleKeys: Set<String>
    let hidden: Int
    let allVisible: Bool

    init(loaded: [CameraFile], visible: [CameraFile], picked: Set<String>) {
        files = loaded.filter { picked.contains($0.key) }
        visibleKeys = Set(visible.map(\.key))
        hidden = files.count - visibleKeys.intersection(picked).count
        allVisible = !visibleKeys.isEmpty && visibleKeys.isSubset(of: picked)
    }

    func toggleVisible(_ picked: Set<String>) -> Set<String> {
        allVisible ? picked.subtracting(visibleKeys) : picked.union(visibleKeys)
    }
}

struct CardBrowser: View {
    @EnvironmentObject private var camera: CameraStore
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var routes: Routes
    @State private var selected = Set<String>()
    @State private var selecting = false
    @State private var pendingSave: CameraFile?
    @State private var filter = TransferFormat.all
    @State private var untransferred = false
    @State private var preview: AlbumPhoto?
    @State private var openingImage: UIImage?
    @State private var query = ""

    private struct Scan: Equatable {
        let online: Bool
        let refresh: Int
        let repair: Int
    }
    @State private var reloadCount = 0
    @State private var missing = Set<UUID>()

    private var saved: Set<String> {
        guard camera.simulated || camera.info?.identity.isEmpty == false else { return [] }
        let keys = Set(library.shots.compactMap { missing.contains($0.id) ? nil : $0.importedFrom }
                       + library.movies.compactMap { missing.contains($0.id) ? nil : $0.importedFrom })
        // 没有拍摄日期的卡片条目可能重用句柄，不据此隐藏新文件。
        if camera.simulated { return keys }
        return keys.subtracting(camera.files.lazy.filter { $0.dateString.isEmpty }.map(\.key))
    }
    private var filtered: [CameraFile] {
        let done = saved
        return camera.files.filter {
            filter.includes($0) && (!untransferred || !done.contains($0.key)) &&
            (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.dateString.contains(query))
        }
    }

    var body: some View {
        let visible = filtered
        let selection = CardSelection(loaded: camera.files, visible: visible, picked: selected)
        VStack(spacing: 9) {
            HStack(spacing: 6) {
                Text(selecting ? "已选 \(selection.files.count) \(selection.files.contains(where: \.movie) ? "项" : "张")" : "相机相册").font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.75)
                Spacer()
                if camera.online {
                    Button(selecting ? "取消" : "选择") {
                        if selecting { selected.removeAll() }
                        selecting.toggle()
                    }
                    .font(.subheadline.weight(.medium)).padding(.horizontal, 16).frame(height: 38)
                    .background(Color.tile, in: Capsule()).frame(minHeight: 44)
                    if !selecting {
                        RoundButton(symbol: "arrow.clockwise", label: "刷新相册", action: refresh).disabled(camera.loading)
                    }
                }
                TransferButton()
            }.padding(.horizontal, 18).padding(.top, 12)
            if !camera.online {
                Spacer()
                if camera.reconnecting {
                    ProgressView()
                    Text(camera.message ?? "正在恢复连接").font(.headline)
                    if camera.waitingForWiFi { Button("已唤醒，立即重试") { camera.retryAfterWake() } }
                    Button("取消重连") { camera.disconnect(abrupt: true) }
                } else {
                    EmptyPanel(symbol: "sdcard", title: "连接后就能挑选原片", message: camera.message ?? "可传照片和视频原件。传入图库后，可以离线调色、回放或分享。", actionTitle: "连接相机") { routes.quickConnect(camera) }
                }
                Spacer()
            } else {
                browser(visible, selection: selection)
            }
        }
        .fullScreenCover(item: $preview, onDismiss: {
            openingImage = nil
            if let file = pendingSave {
                pendingSave = nil
                if camera.online { camera.enqueue([file]); selected.remove(file.key) }
            }
            if !selected.isEmpty { selecting = true }
        }) { file in
            AlbumLightbox(file: file, image: openingImage, items: filtered.map(AlbumPhoto.remote), selected: $selected, more: nextPage) {
                pendingSave = $0.file
            }
        }
        .task(id: Scan(online: camera.online, refresh: reloadCount, repair: library.repairRevision)) {
            guard camera.online else { return }
            let result = await library.unavailableImports()
            if !Task.isCancelled { missing = result }
        }
        .onChange(of: camera.online) { _, online in
            selected.removeAll()
            selecting = false
            if !online { preview = nil; pendingSave = nil }
        }
    }

    private func nextPage() {
        camera.loadNearEnd(format: filter, query: query, excluding: untransferred ? saved : [])
    }

    private func refresh() {
        guard !camera.loading else { return }
        selected.removeAll()
        selecting = false
        reloadCount &+= 1
        camera.refresh()
    }

    private func browser(_ displayed: [CameraFile], selection: CardSelection) -> some View {
        let imported = saved
        let chosen = selection.files
        return VStack(spacing: 9) {
            HStack {
                if camera.simulated { Label("演示相机", systemImage: "play.circle") }
                else { Text(camera.info?.model ?? "") }
                Spacer()
                Button(camera.auto ? "边拍边传 · 开启" : "边拍边传") { routes.panel = .auto }
            }.font(.footnote).padding(.horizontal, 18)
            Picker("文件格式", selection: $filter) {
                ForEach([TransferFormat.all, .raw, .rendered, .movies], id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented).padding(.horizontal, 18)
            HStack {
                Image(systemName: "magnifyingglass")
                TextField("文件名或日期，如 202612", text: $query).autocorrectionDisabled()
                if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill") } }
            }.font(.subheadline).padding(10).panel(radius: 11).padding(.horizontal, 18)
            HStack {
                Button { untransferred.toggle() } label: {
                    Label("未传入", systemImage: untransferred ? "checkmark.circle.fill" : "circle")
                }
                Spacer()
                if camera.loading { ProgressView().controlSize(.small) }
                Text("\(displayed.count) \(displayed.contains(where:\.movie) ? "项" : "张")\(camera.more ? "+" : "")").foregroundStyle(Color.subtle).monospacedDigit()
                if selecting {
                    Button(selection.allVisible ? "取消全选" : "全选已加载") {
                        selected = selection.toggleVisible(selected)
                    }.disabled(displayed.isEmpty)
                }
            }.font(.subheadline).padding(.horizontal, 18).frame(minHeight: 30)
            AlbumGrid(photos: displayed.map(AlbumPhoto.remote), columns: 3, local: false, imported: imported, selecting: selecting, selected: $selected,
                     active: preview == nil && !camera.queueVisible && routes.panel == nil,
                     loading: camera.loading, canPage: camera.more && camera.galleryError == nil, camera: camera,
                     show: { openingImage = $1; preview = $0 }, more: nextPage, reload: refresh)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    if displayed.isEmpty && camera.galleryError == nil {
                        if camera.loading || camera.more {
                            VStack(spacing: 10) {
                                ProgressView()
                                Text(query.isEmpty && filter == .all && !untransferred ? "正在读取相册" : "正在存储卡中查找")
                                    .smallCaption()
                            }.allowsHitTesting(false)
                        } else { Text(filter == .movies ? "暂时没有可传入的视频" : "暂时没有符合条件的文件").smallCaption().allowsHitTesting(false) }
                    }
                }
            if let problem = camera.galleryError {
                HStack {
                    Text(problem).font(.footnote).lineLimit(3)
                    Button("重试", action: refresh)
                }.padding(.horizontal, 16)
            }
            if selecting {
                if selection.hidden > 0 {
                    Text("已选的 \(selection.hidden) 项在其他筛选中，将一并传入").smallCaption()
                }
                Group {
                    if !chosen.isEmpty {
                        let size = chosen.reduce(Int64(0)) { $0 + Int64($1.size) }
                        Button("传入图库  ·  \(chosen.count) \(chosen.contains(where:\.movie) ? "项" : "张")  \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))") {
                            camera.enqueue(chosen)
                            selected.removeAll()
                            selecting = false
                        }.buttonStyle(GoldButton())
                        .accessibilityIdentifier("download-selected")
                    } else {
                        Text("横向滑动选片，停在边缘继续滚动").smallCaption().frame(maxWidth: .infinity)
                    }
                }.frame(height: 52).padding(.horizontal, 16).padding(.bottom, 5)
            } else {
                Text("轻点看大图  ·  点「选择」后可滑动多选").smallCaption().padding(.bottom, 5)
            }
        }
    }
}

private struct PhotoPreview: View {
    let file: CameraFile
    var body: some View {
        GeometryReader { bounds in
            ZStack {
                Color.panel
                if let thumb = file.thumb, let image = UIImage(data: thumb) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    VStack {
                        Image(systemName: "photo").font(.title2)
                        Text(file.name).font(.caption2).lineLimit(1).minimumScaleFactor(0.6)
                    }.padding(5).foregroundStyle(Color.subtle)
                }
            }.frame(width: bounds.size.width, height: bounds.size.height).clipped()
        }
    }
}

struct QueueView: View {
    @EnvironmentObject private var camera: CameraStore
    @EnvironmentObject private var routes: Routes
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack {
                if camera.jobs.isEmpty {
                    EmptyPanel(symbol: "arrow.down.to.line", title: "暂无传输任务", message: "在相机相册选中照片或视频，传输进度会显示在这里。", actionTitle: "去选片") { dismiss(); routes.tab = .card }
                } else {
                    List {
                        Section {
                            HStack {
                                Text("已完成 \(camera.jobs.count - camera.pending) / \(camera.jobs.count)").monospacedDigit()
                                Spacer()
                                if camera.pending > 0 {
                                    if camera.reconnecting { Button("取消重连") { camera.disconnect(abrupt: true) } }
                                    else if camera.downloading { Button("全部暂停") { camera.pauseAll() } }
                                    else if camera.online { Button("继续 / 重试") { camera.resumeAll() } }
                                    else { Button("重新连接") { dismiss(); routes.quickConnect(camera) } }
                                }
                            }
                            if camera.reconnecting {
                                HStack {
                                    ProgressView().controlSize(.small)
                                    Text(camera.message ?? "正在恢复连接").font(.subheadline)
                                }
                                if camera.waitingForWiFi { Button("已唤醒，立即重试") { camera.retryAfterWake() } }
                            } else if !camera.online, let message = camera.message {
                                Text(message).font(.footnote).foregroundStyle(Color.orange)
                            }
                        } footer: { Text("批量传图时请保持前台。意外断线会尝试重连原相机，支持分段读取时可续传。左滑可移除任务。") }
                        ForEach(camera.jobs) { job in
                            HStack(spacing: 12) {
                                PhotoPreview(file: job.file).frame(width: 60, height: 60).clipShape(.rect(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(job.file.name).font(.subheadline.bold()).lineLimit(1)
                                    ProgressView(value: job.progress)
                                    if job.state == .downloading {
                                        let size = ByteCountFormatter.string(fromByteCount: Int64(job.file.size), countStyle: .file)
                                        Text([size, camera.transferRate].compactMap { $0 }.joined(separator: " · ")).smallCaption()
                                    } else { Text(job.state.text).smallCaption() }
                                }
                                Text(job.progress.formatted(.percent.precision(.fractionLength(0)))).font(.footnote.monospacedDigit())
                            }
                            .swipeActions {
                                if job.state != .downloading { Button("移除", role: .destructive) { camera.remove(job) } }
                            }
                        }
                        if camera.jobs.contains(where: { $0.state.finished }) {
                            Button("清理已完成记录") { camera.clearCompleted() }
                        }
                    }
                    Button("去图库修图") { dismiss(); routes.tab = .library }.buttonStyle(GoldButton()).padding()
                }
            }.navigationTitle("传输队列").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("完成") { dismiss() } }
        }
    }
}

struct AutoView: View {
    @EnvironmentObject private var camera: CameraStore
    @EnvironmentObject private var routes: Routes
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if camera.online {
                        Toggle(camera.receiverFormat == .movies ? "自动传入新视频" : "自动传入新照片", isOn: Binding(get: { camera.auto }, set: camera.setAuto))
                        if camera.canRememberAutoImport {
                            Toggle("下次连接也自动接收所选格式", isOn: Binding(get: { camera.rememberAutoImport }, set: camera.rememberAutoImport))
                        }
                    } else {
                        Button("先连接相机") { routes.quickConnect(camera) }
                    }
                } footer: {
                    Text(camera.simulated ? "演示相机只产生样片 JPEG，照片模式下均可接收。选择「视频」时没有可接收的文件。" : "只接收开启后新增的文件。回到前台或重连原相机后会检查漏传，手动断开会停止接收。")
                }
                Section("自动接收的格式") {
                    Picker("格式", selection: $camera.receiverFormat) {
                        ForEach(TransferFormat.allCases, id: \.self) { Text($0.autoTitle) }
                    }.pickerStyle(.inline).labelsHidden()
                }
                Section { Text("RAW + JPEG 同拍时，选「仅 RAW」可只传 NEF。选「全部照片」会保留两个文件。要接收视频，请单独选「视频」。").smallCaption() }
            }
            .navigationTitle("边拍边传").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }
    }
}
