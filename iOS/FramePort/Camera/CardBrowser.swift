import SwiftUI

struct CardBrowser: View {
    @EnvironmentObject private var camera: CameraStore
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var routes: Routes
    @State private var selected = Set<UInt32>()
    @State private var filter = TransferFormat.all
    @State private var untransferred = false
    @State private var preview: CameraFile?
    @State private var query = ""

    private var saved: Set<String> { Set(library.shots.compactMap(\.importedFrom)) }
    private var filtered: [CameraFile] {
        let done = saved
        return camera.files.filter {
            filter.includes($0) && (!untransferred || !done.contains($0.key)) &&
            (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.dateString.contains(query))
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 6) {
                Text("相机相册").font(.title2.bold())
                Spacer()
                if camera.online {
                    RoundButton(symbol: "arrow.clockwise", label: "刷新相册") {
                        camera.refresh()
                        selected.removeAll()
                    }.disabled(camera.loading)
                }
                TransferButton()
            }.padding(.horizontal, 18).padding(.top, 12)
            if !camera.online {
                Spacer()
                if camera.reconnecting {
                    ProgressView()
                    Text(camera.message ?? "正在恢复连接").font(.headline)
                    Button("取消重连") { camera.disconnect(abrupt: true) }
                } else {
                    EmptyPanel(symbol: "sdcard", title: "连接后就能挑选原片", message: camera.message ?? "支持 NEF、JPEG 和 HEIF。照片传到图库后，可以离线调色或分享。", actionTitle: "连接相机") { routes.connect() }
                }
                Spacer()
            } else {
                browser
            }
        }
        .sheet(item: $preview) { file in
            NavigationStack {
                VStack(spacing: 16) {
                    PhotoPreview(file: file).aspectRatio(1, contentMode: .fit)
                    Text(file.name).font(.headline)
                    Text("相机缩略图  ·  " + ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file)).smallCaption()
                    if let date = file.date { Text(date.formatted()).smallCaption() }
                    Button("传入图库查看原片") {
                        preview = nil
                        Task { try? await Task.sleep(for: .milliseconds(350)); camera.enqueue([file]) }
                    }.buttonStyle(GoldButton())
                }.padding()
                .toolbar { Button("关闭") { preview = nil } }
            }
        }
        .onChange(of: filter) { _, _ in selected.removeAll() }
        .onChange(of: query) { _, _ in selected.removeAll() }
        .onChange(of: untransferred) { _, _ in selected.removeAll() }
        .onChange(of: camera.online) { _, _ in selected.removeAll() }
    }

    private var browser: some View {
        let displayed = filtered
        let imported = saved
        let chosen = displayed.filter { selected.contains($0.id) }
        return VStack(spacing: 13) {
            HStack {
                if camera.simulated { Label("演示相机", systemImage: "play.circle") }
                else { Text(camera.info?.model ?? "") }
                Spacer()
                Button(camera.auto ? "边拍边传 · 开启" : "边拍边传") { routes.panel = .auto }
            }.font(.footnote).padding(.horizontal, 18)
            Picker("文件格式", selection: $filter) {
                ForEach([TransferFormat.all, .raw, .rendered], id: \.self) { Text($0.rawValue) }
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
                Text("\(displayed.count) 张").foregroundStyle(Color.subtle)
                Button(!displayed.isEmpty && chosen.count == displayed.count ? "取消全选" : "全选已加载") {
                    selected = chosen.count == displayed.count ? [] : Set(displayed.map(\.id))
                }
            }.font(.subheadline).padding(.horizontal, 18)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 3), spacing: 3) {
                    ForEach(displayed) { file in
                        let checked = selected.contains(file.id)
                        Button {
                            if checked { selected.remove(file.id) } else { selected.insert(file.id) }
                        } label: {
                            PhotoPreview(file: file).aspectRatio(1, contentMode: .fit)
                                .overlay(alignment: .topTrailing) {
                                    Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(checked ? Color.gold : .white)
                                        .font(.title3).background(.black.opacity(0.45), in: Circle()).padding(7)
                                }
                                .overlay(alignment: .bottomLeading) {
                                    HStack(spacing: 4) {
                                        Text(file.ext)
                                        if imported.contains(file.key) { Image(systemName: "checkmark") }
                                    }.font(.caption2.bold()).foregroundStyle(.white).padding(5)
                                        .background(.black.opacity(0.6), in: .rect(cornerRadius: 5)).padding(6)
                                }
                                .overlay { if checked { Rectangle().strokeBorder(Color.gold, lineWidth: 2) } }
                        }
                        .contextMenu { Button("预览缩略图") { preview = file } }
                        .accessibilityLabel(file.name).accessibilityAddTraits(checked ? .isSelected : [])
                    }
                }
                if let problem = camera.galleryError {
                    EmptyPanel(symbol: "exclamationmark.circle", title: "读取暂停", message: problem, actionTitle: "重试") { camera.refresh() }
                } else if camera.more && !camera.loading {
                    Button("继续加载") { camera.refresh(next: true) }.padding()
                } else if displayed.isEmpty && !camera.loading {
                    Text("暂时没有符合条件的照片").smallCaption().padding(40)
                }
            }.refreshable { selected.removeAll(); camera.refresh() }.scrollDismissesKeyboard(.immediately)
            if !chosen.isEmpty {
                let size = chosen.reduce(Int64(0)) { $0 + Int64($1.size) }
                Button("传入图库  ·  \(chosen.count) 张  \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))") {
                    camera.enqueue(chosen)
                    selected.removeAll()
                }.buttonStyle(GoldButton()).padding(.horizontal, 16).padding(.bottom, 10)
                    .accessibilityIdentifier("download-selected")
            } else {
                Text("轻点选片，长按预览  ·  原文件保留在相机中").smallCaption().padding(.bottom, 10)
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
                    EmptyPanel(symbol: "arrow.down.to.line", title: "暂无传输任务", message: "在相机相册选中照片，传输进度会显示在这里。", actionTitle: "去选片") { dismiss(); routes.tab = .card }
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
                                    else { Button("重新连接") { dismiss(); routes.connect() } }
                                }
                            }
                            if camera.reconnecting {
                                HStack {
                                    ProgressView().controlSize(.small)
                                    Text(camera.message ?? "正在恢复连接").font(.subheadline)
                                }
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
                        Toggle("自动传入新照片", isOn: Binding(get: { camera.auto }, set: camera.setAuto))
                    } else {
                        Button("先连接相机") { routes.connect() }
                    }
                } footer: {
                    Text(camera.simulated ? "演示相机只产生样片 JPEG，将忽略格式筛选。" : "仅接收开启后新拍摄的照片。回到前台或重连原相机后会检查漏传的照片，手动断开会停止接收。")
                }
                Section("自动接收的格式") {
                    Picker("格式", selection: $camera.autoFormat) {
                        ForEach(TransferFormat.allCases, id: \.self) { Text($0.rawValue) }
                    }.pickerStyle(.inline).labelsHidden().disabled(camera.simulated)
                }
                Section { Text("RAW + JPEG 同拍时，选「仅 RAW」可只传 NEF。选「全部」会保留两个文件。").smallCaption() }
            }
            .navigationTitle("边拍边传").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }
    }
}
