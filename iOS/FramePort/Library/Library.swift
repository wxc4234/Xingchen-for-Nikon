import SwiftUI
import PhotosUI

private struct Album: Codable {
    var shots: [Shot] = []
    var looks: [SavedLook] = []
}

actor ImportWorker {
    static let shared = ImportWorker()

    func stage(_ url: URL, name: String, origin: Origin, date: Date?) throws -> Shot {
        let entry = try Shot.read(url, name: name, origin: origin, fallbackDate: date)
        try FileManager.default.copyItem(at: url, to: entry.original)
        return entry
    }

    func installLUT(_ url: URL, id: UUID) throws {
        _ = try Cube(file: url)
        try FileManager.default.copyItem(at: url, to: Paths.lut(id))
    }
}

@MainActor
final class Library: ObservableObject {
    @Published private var album = Album()
    @Published var alert: String?
    @Published var progress: String?
    @Published var notice: String?
    @Published var editor: Shot?
    @Published var copied: Recipe?
    @Published private var undoBatch: [UUID: Recipe] = [:]
    private var locked = false
    private var dismissTask: Task<Void, Never>?
    private var importing: Task<Void, Never>?
    var shots: [Shot] { album.shots }
    var looks: [SavedLook] { album.looks }
    var canUndo: Bool { !undoBatch.isEmpty }

    private let catalog: URL

    init(catalog: URL = Paths.index) {
        self.catalog = catalog
        do {
            for url in [Paths.originals, Paths.cache] {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            }
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.environment["FRAMEPORT_TEST_RAW"] == "1",
               Paths.root.path.hasPrefix(URL.temporaryDirectory.path) {
                let fixture = URL.documentsDirectory.appending(path: "FramePortFixtures/DSC_0060_DX_Lossless.NEF")
                if FileManager.default.fileExists(atPath: fixture.path) { load(files: [fixture]) }
            }
            #endif
            if FileManager.default.fileExists(atPath: catalog.path) {
                album = try JSONDecoder().decode(Album.self, from: Data(contentsOf: catalog))
            }
        } catch {
            // 索引损坏时避免用空列表覆盖旧文件。
            locked = true
            alert = "图库暂时无法打开，已暂停写入并保留原片。\n\(error.localizedDescription)"
        }
    }

    func toast(_ text: String) {
        dismissTask?.cancel()
        notice = text
        dismissTask = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { notice = nil }
        }
    }

    private func commit(_ updated: Album) throws {
        guard !locked else { throw Note("资料库处于只读状态。") }
        try JSONEncoder().encode(updated).write(to: catalog, options: [.atomic, .completeFileProtection])
        album = updated
    }

    @discardableResult
    func add(_ url: URL, name: String, origin: Origin, key: String? = nil, date: Date? = nil) async throws -> (shot: Shot, isNew: Bool) {
        var entry = try await ImportWorker.shared.stage(url, name: name, origin: origin, date: date)
        entry.importedFrom = key
        var keep = false
        defer { if !keep { try? FileManager.default.removeItem(at: entry.original) } }
        try Task.checkCancellation()
        if let existing = shots.first(where: { $0.digest == entry.digest && FileManager.default.fileExists(atPath: $0.original.path) }) {
            if let key, existing.importedFrom != key {
                try update([existing.id]) { $0.importedFrom = key }
            }
            return (existing, false)
        }
        var updated = album
        updated.shots.insert(entry, at: 0)
        try commit(updated)
        keep = true
        return (entry, true)
    }

    func demo(_ sample: Demo) {
        guard let url = sample.url else { alert = "找不到样片"; return }
        Task {
            do { editor = try await add(url, name: sample.rawValue + ".jpg", origin: .sample).shot }
            catch { alert = error.localizedDescription }
        }
    }

    func stopImport() { importing?.cancel() }

    func load(items: [PhotosPickerItem] = [], files: [URL] = [], samples: [Demo] = []) {
        let count = items.count + files.count + samples.count
        guard count > 0, importing == nil else { return }
        importing = Task {
            defer { progress = nil; importing = nil }
            var new = 0, repeated = 0, failed = 0
            var lastError = ""
            var single: Shot?
            for i in 0..<count {
                if Task.isCancelled { break }
                progress = "正在导入  \(i + 1) / \(count)"
                do {
                    let url: URL
                    if !items.isEmpty {
                        guard let file = try await items[i].loadTransferable(type: PickedFile.self) else {
                            throw Note("请先从 iCloud 下载照片。")
                        }
                        url = file.url
                    } else if !samples.isEmpty, let sample = samples[i].url {
                        url = sample
                    } else if files.indices.contains(i) {
                        url = files[i]
                    } else { throw Note("文件不可用") }
                    let scoped = !files.isEmpty && url.startAccessingSecurityScopedResource()
                    defer {
                        if scoped { url.stopAccessingSecurityScopedResource() }
                        if !items.isEmpty { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
                    }
                    let result = try await add(url, name: samples.isEmpty ? url.lastPathComponent : samples[i].rawValue + ".jpg",
                                               origin: samples.isEmpty ? .phone : .sample)
                    if result.isNew { new += 1 } else { repeated += 1 }
                    single = result.shot
                } catch is CancellationError { break }
                catch { failed += 1; lastError = error.localizedDescription }
            }
            let summary = "导入 \(new) 张" + (repeated > 0 ? "，跳过 \(repeated) 张重复照片" : "")
            if failed > 0 { alert = "\(summary)，失败 \(failed) 张。\n\(lastError)" }
            else if count == 1, let single, !Task.isCancelled { editor = single }
            else { toast((Task.isCancelled ? "已停止，" : "") + summary) }
        }
    }

    func update(_ ids: Set<UUID>, change: (inout Shot) -> Void) throws {
        var copy = album
        for i in copy.shots.indices where ids.contains(copy.shots[i].id) {
            change(&copy.shots[i])
        }
        try commit(copy)
    }

    func apply(_ recipe: Recipe, to ids: Set<UUID>, full: Bool) throws {
        try adjust(ids) { shot in
            shot.recipe = shot.recipe.applying(recipe, full: full)
            if shot.recipe.cameraMark?.custom == nil && shot.automaticFields.isEmpty { shot.recipe.cameraMark = nil }
        }
    }

    func applyMark(_ mark: CameraMark?, to ids: Set<UUID>) throws {
        let eligible = Set(shots.filter { ids.contains($0.id) && $0.canApplyMark(mark) }.map(\.id))
        guard !eligible.isEmpty else { throw Note("没有可应用的照片，可先在单张编辑中补填参数。") }
        try adjust(eligible) { photo in
            photo.recipe = photo.withMark(mark)
        }
    }

    func optimize(_ ids: Set<UUID>) throws {
        try adjust(ids) { photo in
            photo.recipe.grade.auto = true
            if photo.recipe.grade.autoMix == 0 { photo.recipe.grade.autoStrength = nil }
        }
    }

    private func adjust(_ ids: Set<UUID>, change: (inout Shot) -> Void) throws {
        let old = Dictionary(uniqueKeysWithValues: shots.filter { ids.contains($0.id) }.map { ($0.id, $0.recipe) })
        try update(ids, change: change)
        undoBatch = old
        toast("已调整 \(ids.count) 张，可在图库撤销")
    }

    func restoreBatch() {
        do {
            try update(Set(undoBatch.keys)) { shot in
                if let recipe = undoBatch[shot.id] { shot.recipe = recipe }
            }
            undoBatch = [:]
            toast("已撤销批量调整")
        } catch { alert = error.localizedDescription }
    }

    func save(_ shot: Shot) throws {
        let changed = shots.first(where: { $0.id == shot.id })?.recipe != shot.recipe
        try update([shot.id]) {
            $0.recipe = shot.recipe
            $0.favorite = shot.favorite
            $0.stars = shot.stars
        }
        if changed { undoBatch[shot.id] = nil }
    }

    func remove(_ ids: Set<UUID>) throws {
        let entries = shots.filter { ids.contains($0.id) }
        var copy = album
        copy.shots.removeAll { ids.contains($0.id) }
        // 先提交索引再清理应用副本，不触及相机存储卡和系统相册。
        try commit(copy)
        for entry in entries {
            undoBatch[entry.id] = nil
            try? FileManager.default.removeItem(at: entry.original)
        }
    }

    func saveLook(_ name: String, _ grade: Grade) throws {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw Note("请给预设起一个名字") }
        var copy = album
        copy.looks.insert(SavedLook(name: String(title.prefix(24)), grade: grade), at: 0)
        try commit(copy)
    }

    func removeLook(_ id: UUID) throws {
        var copy = album
        copy.looks.removeAll { $0.id == id }
        // 已编辑照片可能引用这份 LUT，移除快捷预设时保留其源文件。
        try commit(copy)
    }

    func importLUT(_ url: URL) async throws -> Grade {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let id = UUID()
        try await ImportWorker.shared.installLUT(url, id: id)
        var grade = Grade()
        grade.cubeID = id
        try saveLook(url.deletingPathExtension().lastPathComponent, grade)
        return grade
    }
}
