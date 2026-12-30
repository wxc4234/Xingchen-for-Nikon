import Foundation
import Combine
@preconcurrency import ImageCaptureCore

enum CableImport {
    static func supported(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return Movie.accepts(name) || ["jpg","jpeg","heic","heif","hif","nef","nrw","dng","tiff","tif","png","arw","cr2","cr3","raf","rw2","orf"].contains(ext)
    }

    @MainActor
    static func add(_ url: URL, name: String, size: Int64, date: Date?, to library: Library) async throws -> Bool {
        try Task.checkCancellation()
        let info = try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard supported(name),info.isRegularFile == true,info.isSymbolicLink != true,
              size>0,Int64(info.fileSize ?? 0)==size else { throw Note("USB 文件不完整或格式不支持") }
        if Movie.accepts(name) { return try await library.addMovie(url,name:name,downloaded:true) }
        return try await library.add(url,name:(name as NSString).lastPathComponent,origin:.camera,date:date).isNew
    }
}

struct CableFile: Identifiable {
    let file: ICCameraFile
    let name: String
    let bytes: Int64
    let date: Date?
    var id: ObjectIdentifier { ObjectIdentifier(file) }
    var video: Bool { Movie.accepts(name) }

    init?(_ item: ICCameraItem) {
        guard let file = item as? ICCameraFile, let name = file.originalFilename ?? file.name,
              CableImport.supported(name), file.fileSize>0 else { return nil }
        self.file = file
        self.name = (name as NSString).lastPathComponent
        bytes = file.fileSize
        date = file.fileCreationDate ?? file.creationDate
    }
}

// ImageCaptureCore 只打开用户选中的设备。无需控制权限，也不调用机身删除接口。
@MainActor
final class USBReader: NSObject,ObservableObject {
    @Published private(set) var cameras = [ICCameraDevice]()
    @Published private(set) var active: ICCameraDevice?
    @Published private(set) var items = [CableFile]()
    @Published private(set) var message = "连接相机的数据线，将机身 USB 模式设为 MTP/PTP。"
    @Published private(set) var progress: String?
    @Published private(set) var denied = false
    @Published var selection = Set<ObjectIdentifier>()
    private var browser: ICDeviceBrowser?
    private var run: Task<Void,Never>?
    private var refresh: Task<Void,Never>?
    private var pending: CheckedContinuation<URL,Error>?
    private var pendingID: UUID?
    private var transfer: Progress?
    private var watchdog: Task<Void,Never>?

    func start() async {
        stop()
        let deviceBrowser = ICDeviceBrowser()
        // 某些运行环境带有框架，但设备发现与授权方法并未实现。
        guard deviceBrowser.responds(to:NSSelectorFromString("requestContentsAuthorizationWithCompletion:")),
              deviceBrowser.responds(to:#selector(ICDeviceBrowser.start)) else {
            message = "当前系统无法使用 USB 相机，请从文件或读卡器导入。"
            return
        }
        browser = deviceBrowser
        deviceBrowser.delegate = self
        let access = await deviceBrowser.requestContentsAuthorization()
        guard browser === deviceBrowser, !Task.isCancelled else { return }
        denied = access != .authorized
        guard !denied else {
            message = "系统未允许访问外接设备内容，请检查隐私设置，或改用文件和读卡器。"
            return
        }
        message = "等待 USB 相机。请解锁手机、打开相机，并确认使用可传输数据的线缆。"
        deviceBrowser.start()
    }

    func stop() {
        disconnect()
        browser?.delegate = nil
        if browser?.isBrowsing == true { browser?.stop() }
        browser = nil
        cameras = []
    }

    private func disconnect() {
        cancel()
        refresh?.cancel()
        active?.delegate = nil
        if active?.hasOpenSession == true { active?.requestCloseSession() }
        active = nil
        selection = []
        items = []
    }

    func open(_ camera: ICCameraDevice) {
        guard progress == nil, cameras.contains(where:{ $0===camera }) else { return }
        disconnect()
        active = camera
        message = "正在读取相机文件目录…"
        camera.delegate = self
        camera.requestOpenSession()
    }

    private func remove(_ device: ICDevice) {
        if active === device {
            disconnect()
            message = "设备已断开。已成功导入的文件仍在图库中。"
        }
        cameras.removeAll { $0===device }
    }

    private func catalog(_ device: ICDevice) {
        guard let camera = active, camera === device else { return }
        refresh?.cancel()
        refresh = Task {
            do { try await Task.sleep(for:.milliseconds(180)) } catch { return }
            guard active === camera else { return }
            let entries = (camera.mediaFiles ?? []).compactMap(CableFile.init)
            items = entries.sorted { ($0.date ?? .distantPast)>($1.date ?? .distantPast) }
            selection.formIntersection(items.map(\.id))
            if progress == nil { message = items.isEmpty ? "暂未读取到照片或视频，请检查存储卡和机身解锁状态。" : "共 \(items.count) 个文件" }
        }
    }

    func cancel() {
        run?.cancel()
        transfer?.cancel()
        if let id = pendingID { resolve(id,.failure(CancellationError())) }
    }

    private func resolve(_ id: UUID,_ result: Result<URL,Error>) {
        guard pendingID == id else { return }
        let callback = pending
        watchdog?.cancel()
        pending = nil
        pendingID = nil
        transfer = nil
        callback?.resume(with:result)
    }

    private func download(_ item: CableFile, into url: URL) async throws -> URL {
        try Task.checkCancellation()
        let id = UUID()
        let directory = url.deletingLastPathComponent()
        return try await withCheckedThrowingContinuation { continuation in
            pendingID = id
            pending = continuation
            let options: [ICDownloadOption:Any] = [.downloadsDirectoryURL:directory,.saveAsFilename:url.lastPathComponent,
                                                  .overwrite:false,.deleteAfterSuccessfulDownload:false,.sidecarFiles:false]
            transfer = item.file.requestDownload(options:options) { [weak self] name,error in
                Task { @MainActor in
                    guard let self,self.pendingID==id else {
                        try? FileManager.default.removeItem(at:directory)
                        return
                    }
                    if let error { self.resolve(id,.failure(error));return }
                    let output = name.map { directory.appendingPathComponent(($0 as NSString).lastPathComponent) } ?? url
                    let resolved = FileManager.default.fileExists(atPath:output.path) ? output : url
                    guard resolved.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL else {
                        self.resolve(id,.failure(Note("设备返回的文件名无效")));return
                    }
                    self.resolve(id,.success(resolved))
                }
            }
            watchdog = Task { [weak self] in
                var last: Int64 = -1, stalled = 0
                while !Task.isCancelled {
                    do { try await Task.sleep(for:.seconds(2)) } catch { return }
                    guard let self,self.pendingID==id else { return }
                    let count = self.transfer?.completedUnitCount ?? 0
                    stalled = count==last ? stalled+1 : 0
                    last = count
                    if stalled >= 90 {
                        self.transfer?.cancel()
                        self.resolve(id,.failure(Note("USB 传输长时间没有进度，请重新连接。")))
                        return
                    }
                }
            }
        }
    }

    func receive(into library: Library) {
        guard let device = active,progress==nil else { return }
        let chosen = items.filter { selection.contains($0.id) }
        guard !chosen.isEmpty else { return }
        progress = "准备导入"
        run = Task {
            defer { progress = nil;run = nil }
            var done = 0, skipped = 0, failures = [String]()
            for (i,item) in chosen.enumerated() {
                if Task.isCancelled || active !== device { break }
                progress = "\(i+1) / \(chosen.count)  ·  \(item.name)"
                do {
                    let ext = (item.name as NSString).pathExtension.lowercased()
                    let target = try Paths.temporary("Import."+ext)
                    defer { try? FileManager.default.removeItem(at:target.deletingLastPathComponent()) }
                    let url = try await download(item,into:target)
                    let added = try await CableImport.add(url,name:item.name,size:item.bytes,date:item.date,to:library)
                    if added { done+=1 } else { skipped+=1 }
                    selection.remove(item.id)
                } catch is CancellationError { break }
                catch { failures.append(item.name+" · "+error.localizedDescription) }
            }
            guard active === device else { return }
            message = (Task.isCancelled ? "已停止 · " : "") + "导入 \(done) 个，重复 \(skipped) 个，失败 \(failures.count) 个"
            if let first=failures.first { message += "\n"+first }
        }
    }
}

extension USBReader: @preconcurrency ICDeviceBrowserDelegate, @preconcurrency ICCameraDeviceDelegate {
    func deviceBrowser(_ browser: ICDeviceBrowser,didAdd device: ICDevice,moreComing: Bool) {
        guard browser === self.browser,let camera = device as? ICCameraDevice,
              !cameras.contains(where:{ $0===camera }) else { return }
        cameras.append(camera)
        if active == nil { message = "点选设备打开存储卡" }
    }
    func deviceBrowser(_ browser: ICDeviceBrowser,didRemove device: ICDevice,moreGoing: Bool) {
        if browser === self.browser { remove(device) }
    }
    func didRemove(_ device: ICDevice) { remove(device) }
    func device(_ device: ICDevice,didOpenSessionWithError error: Error?) {
        guard active === device else { return }
        if let error { disconnect();message = error.localizedDescription }
        else { catalog(device) }
    }
    func device(_ device: ICDevice,didCloseSessionWithError error: Error?) {
        guard active === device else { return }
        disconnect()
        message = error?.localizedDescription ?? "设备会话已结束"
    }
    func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) { catalog(device) }
    func cameraDevice(_ camera: ICCameraDevice,didAdd items: [ICCameraItem]) { catalog(camera) }
    func cameraDevice(_ camera: ICCameraDevice,didRemove items: [ICCameraItem]) { catalog(camera) }
    func cameraDevice(_ camera: ICCameraDevice,didRenameItems items: [ICCameraItem]) { catalog(camera) }
    func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) { catalog(device) }
    func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {
        if device === active { cancel();message = "请解锁外接设备" }
    }
    func cameraDevice(_ camera: ICCameraDevice,didReceiveThumbnail thumbnail: CGImage?,for item: ICCameraItem,error: Error?) {}
    func cameraDevice(_ camera: ICCameraDevice,didReceiveMetadata metadata: [AnyHashable:Any]?,for item: ICCameraItem,error: Error?) {}
    func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}
    func cameraDevice(_ camera: ICCameraDevice,didReceivePTPEvent eventData: Data) {}
    func cameraDevice(_ cameraDevice: ICCameraDevice,shouldGetThumbnailOf item: ICCameraItem) -> Bool { false }
    func cameraDevice(_ cameraDevice: ICCameraDevice,shouldGetMetadataOf item: ICCameraItem) -> Bool { false }
}
