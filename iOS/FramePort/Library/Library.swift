import SwiftUI
import PhotosUI

struct Album: Codable {
    var movies: [Movie]?
    var shots: [Shot] = []
    var looks: [SavedLook] = []
    var smartLooks: [SmartLook]?
}

extension URL {
    // 相机相册仅将可读、长度完整的本机原件标为已传入，不用缓存缩略图作为依据。
    func holdsOriginal(bytes: Int64) -> Bool {
        let fm = FileManager.default
        guard bytes > 0, let info = try? fm.attributesOfItem(atPath: path),
              info[.type] as? FileAttributeType == .typeRegular,
              (info[.size] as? NSNumber)?.int64Value == bytes else { return false }
        return fm.isReadableFile(atPath: path)
    }
}

extension Shot {
    var smartSkipReason: String? {
        if raw && profile?.mode != .native { return "仅支持导出原件" }
        if !original.holdsOriginal(bytes: bytes) { return "原片不可用" }
        if recipe.grade.strength > 0, let id = recipe.grade.cubeID, !FileManager.default.isReadableFile(atPath: Paths.lut(id).path) {
            return "原有 LUT 不可用"
        }
        return nil
    }
}

actor ImportWorker {
    static let shared = ImportWorker()

    func stage(_ url: URL, name: String, origin: Origin, date: Date?) throws -> Shot {
        // 先固定一份私有副本，再读取元数据与摘要，避免在两次读取间来源发生变化。
        let fm = FileManager.default
        let staged = try Paths.temporary(url.lastPathComponent)
        defer { try? fm.removeItem(at: staged.deletingLastPathComponent()) }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw Note("照片来源无效。") }
        try Task.checkCancellation()
        try fm.copyItem(at: url, to: staged)
        let entry = try Shot.read(staged, name: name, origin: origin, fallbackDate: date)
        try Task.checkCancellation()
        try fm.moveItem(at: staged, to: entry.original)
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
    var movies: [Movie] { album.movies ?? [] }
    var shots: [Shot] { album.shots }
    var looks: [SavedLook] { album.looks }
    var smartLooks: [SmartLook] { (album.smartLooks ?? []).filter(\.valid) }
    var canUndo: Bool { !undoBatch.isEmpty }

    private let catalog: URL
    @Published private(set) var repairRevision = 0

    // 打开/刷新相机相册时并行于界面检查旧记录。新导入的原件在落盘后才加入索引。
    func unavailableImports() async -> Set<UUID> {
        let photos = shots
        let clips = movies
        let scan = Task.detached(priority: .utility) {
            var missing = Set<UUID>()
            for photo in photos where photo.importedFrom != nil {
                if Task.isCancelled { break }
                if !photo.original.holdsOriginal(bytes: photo.bytes) { missing.insert(photo.id) }
            }
            for clip in clips where clip.importedFrom != nil {
                if Task.isCancelled { break }
                if !clip.url.holdsOriginal(bytes: clip.bytes) { missing.insert(clip.id) }
            }
            return missing
        }
        return await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
    }

    func snapshot() throws -> Album {
        guard !locked else { throw Note("资料库处于只读状态，请先检查本机索引。") }
        return album
    }

    // 校验在后台临时目录完成。合并时重新读取当前图库，包含备份期间从相机新到的照片。
    // 重复原件只补全缺失或截断的副本，保留本机编辑。索引一次提交，失败时撤回本次变更。
    func merge(_ stage: StagedLibrary) throws -> String {
        var next = try snapshot()
        let incoming = stage.index.album
        var photos = [Shot](), clips = [Movie](), moves = [(URL,URL)]()
        var ids = Set(shots.map(\.id)+movies.map(\.id))
        let localPhotos = Dictionary(shots.map { ($0.digest,$0) }, uniquingKeysWith:{ first,_ in first })
        let localClips = Dictionary(movies.map { ($0.digest,$0) }, uniquingKeysWith:{ first,_ in first })
        var photoHashes = Set<String>(), videoHashes = Set<String>()
        var existing = [(file: URL, bytes: Int64, source: URL, size: Int64)]()
        var skipped = 0
        for shot in incoming.shots {
            guard photoHashes.insert(shot.digest).inserted else { skipped+=1;continue }
            if let old = localPhotos[shot.digest] {
                existing.append((old.original,old.bytes,stage.staged(shot.original),shot.bytes))
                continue
            }
            guard ids.insert(shot.id).inserted else { throw Note("照片标识冲突，已保留本机图库。") }
            photos.append(shot)
            moves.append((stage.staged(shot.original),shot.original))
        }
        for movie in incoming.movies ?? [] {
            guard videoHashes.insert(movie.digest).inserted else { skipped+=1;continue }
            if let old = localClips[movie.digest] {
                existing.append((old.url,old.bytes,stage.staged(movie.url),movie.bytes))
                continue
            }
            guard ids.insert(movie.id).inserted else { throw Note("视频标识冲突，已保留本机图库。") }
            clips.append(movie)
            moves.append((stage.staged(movie.url),movie.url))
        }
        let presets = Set(looks.map(\.id)), presetNames = Set(looks.map(\.name))
        let saved = incoming.looks.filter { !presets.contains($0.id) && !presetNames.contains($0.name) }
        let names = Set(smartLooks.map(\.name))
        let filters = (incoming.smartLooks ?? []).filter { !names.contains($0.name) }
        skipped += incoming.looks.count-saved.count + (incoming.smartLooks?.count ?? 0)-filters.count
        next.shots.insert(contentsOf:photos,at:0)
        next.movies = clips+movies
        next.looks = saved+looks
        next.smartLooks = filters+smartLooks
        let fm = FileManager.default
        let references = ArchiveIndex.references(in:next)
        for lut in stage.index.luts where references.contains(lut.id) {
            let dest = Paths.lut(lut.id)
            if !fm.fileExists(atPath:dest.path) { moves.append((stage.staged(dest),dest)) }
        }
        try Task.checkCancellation()
        var installed = [URL]()
        var repaired = [(URL,URL)]()
        do {
            for item in existing {
                try Task.checkCancellation()
                // 回滚副本放在原件旁。即便回滚本身失败，清理恢复临时目录也不会带走旧文件。
                let previous = item.file.appendingPathExtension(UUID().uuidString + ".previous")
                if try repairIfNeeded(item.file, bytes:item.bytes, from:item.source, size:item.size, backup:previous) {
                    repaired.append((item.file,previous))
                } else { skipped+=1 }
            }
            for (src,dest) in moves {
                try Task.checkCancellation()
                guard !fm.fileExists(atPath:dest.path) else { throw Note("已有同名文件，恢复未覆盖任何原件。") }
                try fm.moveItem(at:src,to:dest)
                installed.append(dest)
            }
            try Task.checkCancellation()
            if !moves.isEmpty || !saved.isEmpty || !filters.isEmpty { try commit(next) }
            for (_, previous) in repaired where fm.fileExists(atPath: previous.path) {
                try? fm.removeItem(at: previous)
            }
            if !repaired.isEmpty { repairRevision &+= 1 }
        } catch {
            var rolledBack = true
            for file in installed {
                do { try fm.removeItem(at: file) } catch { rolledBack = false }
            }
            for (file, previous) in repaired {
                do {
                    if fm.fileExists(atPath: previous.path) {
                        _ = try fm.replaceItemAt(file, withItemAt: previous, options: .usingNewMetadataOnly)
                    } else { try fm.removeItem(at: file) }
                } catch { rolledBack = false }
            }
            if !rolledBack { throw Note("恢复中断，部分文件未能还原，请检查设备存储。") }
            throw error
        }
        let fixed = repaired.isEmpty ? "" : "补全原件 \(repaired.count) 个。"
        return "恢复照片 \(photos.count) 张、视频 \(clips.count) 个、滤镜与预设 \(filters.count+saved.count) 个。\(fixed)跳过已有项目 \(skipped) 个。"
    }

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

    // 只在新文件的摘要与原索引一致时调用。修复沿用旧标识和编辑记录，完整的副本不重写。
    private func repairIfNeeded(_ existing: URL, bytes: Int64, from staged: URL, size: Int64, backup: URL? = nil) throws -> Bool {
        let fm = FileManager.default
        guard !locked, bytes == size, size > 0, existing.deletingLastPathComponent().standardizedFileURL.path == Paths.originals.standardizedFileURL.path else {
            throw Note("原件与记录不符，请检查图库。")
        }
        if fm.fileExists(atPath: existing.path) {
            let info = try fm.attributesOfItem(atPath: existing.path)
            guard let length = (info[.size] as? NSNumber)?.int64Value,
                  info[.type] as? FileAttributeType == .typeRegular, length <= bytes else {
                throw Note("原件大小或类型异常，已保留原文件。")
            }
            if length == bytes { return false }
            // 优先保留硬链接，目标卷不支持时复制旧文件。备份失败则不替换原件。
            if let backup {
                do { try fm.linkItem(at: existing, to: backup) }
                catch { try fm.copyItem(at: existing, to: backup) }
            }
            do {
                _ = try fm.replaceItemAt(existing, withItemAt: staged, options: .usingNewMetadataOnly)
            } catch {
                if let backup, fm.fileExists(atPath: backup.path) {
                    if !fm.fileExists(atPath: existing.path) { try fm.moveItem(at: backup, to: existing) }
                    else if fm.contentsEqual(atPath: existing.path, andPath: backup.path) { try? fm.removeItem(at: backup) }
                }
                throw error
            }
        } else {
            try fm.moveItem(at: staged, to: existing)
        }
        return true
    }

    @discardableResult
    func add(_ url: URL, name: String, origin: Origin, key: String? = nil, date: Date? = nil) async throws -> (shot: Shot, isNew: Bool) {
        var entry = try await ImportWorker.shared.stage(url, name: name, origin: origin, date: date)
        entry.importedFrom = key
        var keep = false
        defer { if !keep { try? FileManager.default.removeItem(at: entry.original) } }
        try Task.checkCancellation()
        if var existing = shots.first(where: { $0.digest == entry.digest }) {
            let repaired = try repairIfNeeded(existing.original, bytes: existing.bytes, from: entry.original, size: entry.bytes)
            if let key, existing.importedFrom != key {
                existing.importedFrom = key
                try update([existing.id]) { $0.importedFrom = key }
            }
            if repaired { repairRevision &+= 1 }
            return (existing, repaired)
        }
        var updated = album
        updated.shots.insert(entry, at: 0)
        try commit(updated)
        keep = true
        return (entry, true)
    }

    @discardableResult
    func addMovie(_ url: URL,name: String,key: String? = nil,downloaded: Bool = false) async throws -> Bool {
        let movie = try await ImportWorker.shared.stageVideo(url,name:name,key:key,downloaded:downloaded)
        var keep = false
        defer { if !keep { try? FileManager.default.removeItem(at:movie.url) } }
        try Task.checkCancellation()
        var items = movies
        var next = album
        if let i = items.firstIndex(where:{ $0.digest==movie.digest }) {
            let repaired = try repairIfNeeded(items[i].url, bytes: items[i].bytes, from: movie.url, size: movie.bytes)
            if let key,items[i].importedFrom != key {
                items[i].importedFrom = key
                next.movies = items
                try commit(next)
            }
            if repaired { repairRevision &+= 1 }
            return repaired
        }
        items.insert(movie,at:0)
        next.movies = items
        try commit(next)
        keep = true
        return true
    }

    func removeMovie(_ movie: Movie) throws {
        guard let current = movies.first(where:{ $0.id==movie.id }) else { return }
        var next = album
        next.movies = movies.filter { $0.id != movie.id }
        try commit(next)
        if FileManager.default.fileExists(atPath:current.url.path) { try FileManager.default.removeItem(at:current.url) }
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
            var new = 0, repeated = 0, failed = 0, clips = 0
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
                    if Movie.accepts(url.lastPathComponent) {
                        if try await addMovie(url,name:url.lastPathComponent) { clips+=1 } else { repeated+=1 }
                        continue
                    }
                    let result = try await add(url, name: samples.isEmpty ? url.lastPathComponent : samples[i].rawValue + ".jpg",
                                               origin: samples.isEmpty ? .phone : .sample)
                    if result.isNew { new += 1 } else { repeated += 1 }
                    single = result.shot
                } catch is CancellationError { break }
                catch { failed += 1; lastError = error.localizedDescription }
            }
            let summary = "导入 \(new) 张" + (clips>0 ? "，视频 \(clips) 个" : "") + (repeated > 0 ? "，跳过 \(repeated) 个重复文件" : "")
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

    // 批量复用只替换智能效果，原来的自动优化、手动数值、LUT、构图和水印保持不变。
    func applySmart(_ look: SmartLook?, to ids: Set<UUID>) throws {
        guard look?.valid != false else { throw Note("配方参数无效。") }
        let eligible = Set(shots.filter { ids.contains($0.id) && $0.smartSkipReason == nil }.map(\.id))
        guard !eligible.isEmpty else { throw Note("没有可调色的照片。") }
        try adjust(eligible) { $0.recipe.grade.smart = look }
        if eligible.count < ids.count {
            toast("已调整 \(eligible.count) 张，跳过 \(ids.count - eligible.count) 张，可撤销")
        }
    }

    @discardableResult
    func saveSmart(_ look: SmartLook, name: String, replacing old: String? = nil) throws -> SmartLook {
        var value = look
        value.name = try SmartLook.title(name)
        guard value.valid else { throw Note("配方参数无效。") }
        var records = smartLooks.filter { $0.name != old }
        guard !records.contains(where: { $0.name == value.name }) else { throw Note("已有同名个人滤镜，请换个名称。") }
        records.insert(value, at: 0)
        var copy = album
        copy.smartLooks = records
        try commit(copy)
        return value
    }

    func removeSmart(_ name: String) throws {
        var copy = album
        copy.smartLooks = smartLooks.filter { $0.name != name }
        try commit(copy)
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
