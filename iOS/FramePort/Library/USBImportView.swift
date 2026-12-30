import SwiftUI
@preconcurrency import ImageCaptureCore

struct USBImportView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var routes: Routes
    @Environment(\.dismiss) private var dismiss
    @StateObject private var reader = USBReader()
    @State private var filter = 0

    private var visible: [CableFile] {
        reader.items.filter { filter == 0 || $0.video == (filter == 2) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(reader.cameras, id:\.objectIDForDisplay) { camera in
                        Button { reader.open(camera) } label: {
                            HStack {
                                Label(camera.name ?? "USB 相机",systemImage:"camera")
                                Spacer()
                                if reader.active === camera { Image(systemName:"checkmark") }
                            }
                        }.disabled(reader.progress != nil)
                    }
                    if reader.cameras.isEmpty {
                        Label("连接 USB 相机",systemImage:"cable.connector")
                            .font(.headline).padding(.vertical,4)
                    }
                    Text(reader.message).font(.subheadline).foregroundStyle(.secondary)
                    if reader.active == nil {
                        Button("重新检测") { Task { await reader.start() } }
                        Button("从文件或读卡器导入") { dismiss(); routes.files = true }
                    }
                } footer: {
                    Text("请选择机身 MTP/PTP 模式。星辰只读取选中的原件，不删除存储卡上的文件。若机身使用大容量存储模式，可改用文件导入。")
                }
                if !reader.items.isEmpty {
                    fileRows
                }
            }
            .navigationTitle("USB 直连相机").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("完成") { dismiss() }.disabled(reader.progress != nil)
            }
            .safeAreaInset(edge:.bottom) {
                if let progress = reader.progress {
                    HStack {
                        ProgressView()
                        Text(progress).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("停止导入") { reader.cancel() }
                    }.padding().background(.bar)
                } else if !reader.selection.isEmpty {
                    Button("导入已选 \(reader.selection.count) 个文件") { reader.receive(into:library) }
                        .buttonStyle(.borderedProminent).foregroundStyle(Color.black)
                        .padding().frame(maxWidth:.infinity).background(.bar)
                }
            }
        }
        .task { await reader.start() }
        .interactiveDismissDisabled(reader.progress != nil)
        .onDisappear { reader.stop() }
    }

    private var fileRows: some View {
        let entries = visible
        let keys = Set(entries.map(\.id))
        let selected = keys.isSubset(of:reader.selection)
        return Section {
            Picker("文件类型",selection:$filter) {
                Text("全部").tag(0)
                Text("照片").tag(1)
                Text("视频").tag(2)
            }.pickerStyle(.segmented)
            if !entries.isEmpty {
                Button(selected ? "取消全选当前分类" : "全选当前分类（\(entries.count)）") {
                    if selected { reader.selection.subtract(keys) } else { reader.selection.formUnion(keys) }
                }
            } else { Text("此分类暂无文件").foregroundStyle(.secondary) }
            ForEach(entries) { item in
                let marked = reader.selection.contains(item.id)
                Button {
                    if marked { reader.selection.remove(item.id) } else { reader.selection.insert(item.id) }
                } label: {
                    HStack(spacing:12) {
                        CablePreview(item:item)
                        VStack(alignment:.leading,spacing:6) {
                            Text(item.name).lineLimit(1).truncationMode(.middle)
                            Text(ByteCountFormatter.string(fromByteCount:item.bytes,countStyle:.file)).smallCaption()
                        }
                        Spacer()
                        Image(systemName:marked ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(marked ? Color.gold : Color.secondary)
                    }.foregroundStyle(Color.white)
                }.accessibilityAddTraits(marked ? .isSelected : [])
            }
        }.disabled(reader.progress != nil)
    }
}

private extension ICCameraDevice {
    var objectIDForDisplay: ObjectIdentifier { ObjectIdentifier(self) }
}

private struct CablePreview: View {
    let item: CableFile
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            if let image { Image(uiImage:image).resizable().scaledToFill() }
            else { Image(systemName:item.video ? "film" : "photo").foregroundStyle(.secondary) }
        }.frame(width:60,height:50).background(Color.ink).clipShape(RoundedRectangle(cornerRadius:6))
            .task(id:item.id) {
                guard image == nil else { return }
                // 用户快速滚动时不必向机身请求沿途每一张缩略图。
                do { try await Task.sleep(for:.milliseconds(150)) } catch { return }
                if let data = try? await item.file.requestThumbnailData(options:[.imageSourceThumbnailMaxPixelSize:180]),
                   !Task.isCancelled { image = UIImage(data:data) }
            }
    }
}
