import SwiftUI
import Photos
import UniformTypeIdentifiers

private struct ShareFiles: Identifiable {
    let id = UUID()
    let urls: [URL]
}

private struct Activity: UIViewControllerRepresentable {
    let urls: [URL]
    let end: (Bool, Error?) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, error in end(completed, error) }
        return controller
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// 上传只在用户选择并明确确认后调用。禁止自动转发重定向，避免凭据和照片被带到另一个地址。
final class WebDAV: NSObject, URLSessionTaskDelegate, Sendable {
    static func folder(_ input: String) throws -> URL {
        guard let url = URL(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else {
            throw Note("请填写已有文件夹的 HTTPS 地址，账号与密码请单独填写。")
        }
        return url
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func put(_ file: URL, into folder: URL, account: String, password: String) async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = 45
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let uniqueName = file.deletingPathExtension().lastPathComponent + "-" + UUID().uuidString.prefix(8) + "." + file.pathExtension
        var request = URLRequest(url: folder.appendingPathComponent(String(uniqueName)))
        request.httpMethod = "PUT"
        request.setValue("*", forHTTPHeaderField: "If-None-Match")
        request.setValue(UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream",
                         forHTTPHeaderField: "Content-Type")
        if !account.isEmpty {
            let credential = Data((account + ":" + password).utf8).base64EncodedString()
            request.setValue("Basic " + credential, forHTTPHeaderField: "Authorization")
        }
        let (_, response) = try await session.upload(for: request, fromFile: file)
        guard let http = response as? HTTPURLResponse else { throw Note("服务未返回有效回复。") }
        guard [200, 201, 204].contains(http.statusCode) else {
            throw Note("服务器返回 \(http.statusCode)，请检查路径和权限。")
        }
    }
}

struct ExportView: View {
    enum Target { case photos, share, upload }
    let shots: [Shot]
    @Environment(\.dismiss) private var dismiss
    @State private var kind: ExportKind
    @State private var quality = 0.94
    @State private var limit: Int
    @State private var progress: Int?
    @State private var running: Task<Void, Never>?
    @State private var share: ShareFiles?
    @State private var temporary = [URL]()
    @State private var message: String?
    @State private var success = false
    @State private var address = ""
    @State private var account = ""
    @State private var password = ""
    @State private var server: URL?
    @State private var revealServer = false
    @State private var confirm = false
    @State private var failures = [Shot]()
    @State private var lastAction = Target.share

    init(shots: [Shot]) {
        self.shots = shots
        _limit = State(initialValue: UserDefaults.standard.integer(forKey: "exportLimit"))
        _kind = State(initialValue: shots.contains { $0.raw && $0.profile?.mode != .native } ? .original : .jpg)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        ForEach(shots.prefix(3)) { shot in
                            PhotoTile(shot: shot).frame(width: 55, height: 55).clipShape(.rect(cornerRadius: 9))
                        }
                        Spacer()
                        Text("共 \(shots.count) 张")
                    }
                    Picker("格式", selection: $kind) {
                        ForEach(ExportKind.allCases, id: \.self) { k in
                            Text(k == .tiff ? "16 位 TIFF" : k.rawValue)
                        }
                    }
                    if kind != .original {
                        Picker("长边", selection: $limit) {
                            Text("原尺寸").tag(0)
                            ForEach([4096, 2048, 1080], id: \.self) { Text("\($0) px") }
                        }
                        if [.jpg, .heic].contains(kind) {
                            HStack {
                                Text("质量")
                                Slider(value: $quality, in: 0.5...1, step: 0.01)
                                Text(quality.formatted(.percent)).monospacedDigit()
                            }
                        }
                    }
                } footer: {
                    if kind == .original {
                        Text("逐字节保留原文件（含 NEF），不包含调色与水印。原始元数据可能包含定位。")
                    } else if kind == .tiff && shots.contains(where: { $0.recipe.raw.cameraPreview == true }) {
                        Text("16 位 TIFF 需要切回 RAW 显影，并关闭边框与水印。")
                    } else if kind == .tiff {
                        Text("高精度成片，不支持叠加边框与水印，文件较大。")
                    } else if shots.contains(where: { $0.recipe.raw.cameraPreview == true }) {
                        Text("机内色彩使用 NEF 中已处理的预览图，尺寸可能小于原片。调色和水印会一起导出。")
                    } else if shots.contains(where: { $0.recipe.cameraMark != nil }) {
                        Text("成片包含参数水印，长边按带背景的成片计算。不附带定位或机身序列号。")
                    } else {
                        Text("应用每张照片的编辑参数，生成新文件，不写入原始定位和机身序列号。")
                    }
                }
                if shots.contains(where: { $0.raw && $0.profile?.mode != .native }) {
                    Text("所选 RAW 中有本机无法显影的文件。为保护画质，请选择「原文件」，或使用配套 JPEG。").font(.footnote).foregroundStyle(Color.orange)
                }
                Section {
                    Button { start(.photos) } label: { Label("保存到系统照片", systemImage: "photo.on.rectangle") }
                    Button { start(.share) } label: { Label("隔空投送、存到文件或分享", systemImage: "square.and.arrow.up") }
                    DisclosureGroup("上传至 WebDAV", isExpanded: $revealServer) {
                        TextField("https://服务器/已有目录/", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("账号", text: $account).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("密码或应用专用密码", text: $password)
                        Text("账号和密码仅用于本次操作。使用 HTTPS PUT，文件名追加随机后缀以防覆盖。").smallCaption()
                        Button("核对上传目标") { prepareUpload() }.disabled(address.isEmpty)
                    }
                }.disabled((kind != .original && shots.contains { $0.raw && $0.profile?.mode != .native }) ||
                           (kind == .tiff && shots.contains { $0.recipe.hasDecoration || $0.recipe.raw.cameraPreview == true }))
                CopyPicksButton(shots: shots)
                if !failures.isEmpty && lastAction != .upload {
                    Button("仅重试失败的 \(failures.count) 张") { start(lastAction, retry: true) }
                }
            }
            .disabled(running != nil)
            .navigationTitle("保存与分享").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(running == nil ? "关闭" : "停止") { if running == nil { dismiss() } else { running?.cancel() } } }
            .interactiveDismissDisabled(running != nil)
            .overlay {
                if let progress {
                    VStack(spacing: 14) {
                        ProgressView()
                        Text("处理第 \(progress) 张").font(.headline)
                        Button("停止") { running?.cancel() }
                    }.padding(30).panel()
                }
            }
            .sheet(item: $share, onDismiss: cleanup) { files in
                Activity(urls: files.urls) { done, error in
                    if let error { message = error.localizedDescription }
                    else if done && failures.isEmpty { dismiss() }
                }
            }
            .confirmationDialog("上传 \(shots.count) 张\(kind.rawValue)至 \(server?.absoluteString ?? "")？", isPresented: $confirm, titleVisibility: .visible) {
                Button("确认上传") { start(.upload) }
                Button("取消", role: .cancel) {}
            }
            .alert(success ? "已完成" : "导出提示", isPresented: .showing($message)) {
                Button("好") {
                    if success { dismiss() }
                    else if !temporary.isEmpty { share = ShareFiles(urls: temporary) }
                }
            } message: { Text(message ?? "") }
        }.onDisappear { if share == nil { cleanup() } }
    }

    private func prepareUpload() {
        do { server = try WebDAV.folder(address); confirm = true }
        catch { message = error.localizedDescription }
    }

    private func cleanup() {
        for url in temporary { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        temporary = []
    }

    private func start(_ action: Target, retry: Bool = false) {
        guard running == nil else { return }
        let files = retry ? failures : shots
        guard !files.isEmpty else { return }
        failures = []
        success = false
        lastAction = action
        running = Task {
            defer { running = nil; progress = nil; password = "" }
            if action == .photos {
                let permission = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                guard permission == .authorized || permission == .limited else {
                    message = "请在 iPhone 设置中允许\(Brand.name)添加照片，或选择存到文件。"
                    return
                }
            }
            var completed = 0
            var firstError: String?
            for (index, shot) in files.enumerated() {
                if Task.isCancelled { break }
                progress = index + 1
                do {
                    let rawName = (shot.name as NSString).deletingPathExtension
                    let cleanName = rawName.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined(separator: "_")
                    let suffix = kind == .original ? "." + shot.ext : "-\(Brand.name)." + kind.ext
                    let url = try Paths.temporary(String(cleanName.prefix(45)) + suffix)
                    var keep = false
                    defer { if !keep { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) } }
                    try await RenderEngine.shared.export(shot, kind: kind, limit: limit, quality: quality, url: url)
                    try Task.checkCancellation()
                    switch action {
                    case .share:
                        temporary.append(url)
                        keep = true
                    case .photos:
                        try await PHPhotoLibrary.shared().performChanges {
                            let request = PHAssetCreationRequest.forAsset()
                            request.addResource(with: .photo, fileURL: url, options: nil)
                        }
                    case .upload:
                        guard let server else { throw Note("请填写上传地址。") }
                        try await WebDAV().put(url, into: server, account: account, password: password)
                    }
                    completed += 1
                } catch is CancellationError { break }
                catch {
                    if firstError == nil { firstError = shot.name + "\n" + error.localizedDescription }
                    failures.append(shot)
                }
            }
            if Task.isCancelled {
                cleanup()
                message = action == .share ? "已停止生成分享文件。" : "已停止，已完成 \(completed) 张。请核对目标位置。"
            } else if let firstError {
                message = "成功 \(completed) 张，失败 \(failures.count) 张。\n\(firstError)" + (temporary.isEmpty ? "" : "\n确认后可分享已生成的照片。")
            } else if action == .share {
                share = ShareFiles(urls: temporary)
            } else {
                success = true
                message = action == .upload ? "服务器已接收 \(completed) 个文件。" : "已保存 \(completed) 张至系统照片。"
            }
        }
    }
}
