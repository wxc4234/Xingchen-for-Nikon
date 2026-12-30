import SwiftUI

private enum Filter: String, CaseIterable {
    case all = "全部", raw = "RAW", edited = "已调色", favorite = "收藏", rated = "已评级", camera = "相机", phone = "本机", sample = "样片"
    func matches(_ shot: Shot) -> Bool {
        switch self {
        case .all: true
        case .raw: shot.raw
        case .favorite: shot.favorite
        case .rated: shot.stars > 0
        case .edited: shot.recipe != Recipe()
        case .camera: shot.origin == .camera
        case .phone: shot.origin == .phone
        case .sample: shot.origin == .sample
        }
    }
}

private enum Order: String, CaseIterable {
    case added = "最近导入", taken = "拍摄时间", stars = "最高评级", size = "文件大小"
}

struct LibraryView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var routes: Routes
    @EnvironmentObject private var camera: CameraStore
    @State private var selected = Set<String>()
    @State private var preview: AlbumPhoto?
    @State private var openingImage: UIImage?
    @State private var pendingEdit: Shot?
    @State private var selecting = false
    @State private var filter = Filter.all
    @State private var order = Order.added
    @State private var searching = false
    @State private var query = ""
    @State private var columns = 3
    @State private var remove = false
    @State private var batch = false
    @State private var batchStamp = false
    @State private var export = false
    @State private var chosenDay: Date?
    @State private var datePicker = false
    @State private var minimumRating = 0
    @State private var undoConfirm = false
    @State private var reviewing = false
    @State private var friendPicks = false

    private var filtered: [Shot] {
        let entries = library.shots.filter { shot in
            filter.matches(shot) && shot.stars >= minimumRating &&
            (chosenDay == nil || Calendar.current.isDate(chosenDay ?? Date(), inSameDayAs: shot.date ?? shot.added)) &&
            (query.isEmpty || [shot.name, shot.model, shot.lens, shot.settings, shot.dateLabel].joined(separator: " ").localizedCaseInsensitiveContains(query))
        }
        switch order {
        case .added: return entries
        case .taken: return entries.sorted { ($0.date ?? $0.added) > ($1.date ?? $1.added) }
        case .stars: return entries.sorted { $0.stars > $1.stars }
        case .size: return entries.sorted { $0.bytes > $1.bytes }
        }
    }

    var body: some View {
        let list = filtered
        let chosen = list.filter { selected.contains($0.id.uuidString) }
        VStack(spacing: 13) {
            heading(list: list)
            if library.shots.isEmpty {
                Spacer()
                EmptyPanel(symbol: "photo.stack", title: "从一张照片开始", message: "导入手机照片、读卡器里的 NEF，或先用内置样片试试修图。", actionTitle: "导入照片") { routes.showSources = true }
                Spacer()
            } else {
                if !selecting { filters(canReview: !list.isEmpty) }
                if list.isEmpty {
                    Spacer()
                    EmptyPanel(symbol: "magnifyingglass", title: "没有匹配的照片", message: "试试其他文件名、日期或评级。", actionTitle: "清空筛选") {
                        filter = .all; chosenDay = nil; query = ""; minimumRating = 0
                    }
                    Spacer()
                } else {
                    AlbumGrid(photos: list.map(AlbumPhoto.local), columns: columns, local: true,
                              imported: [], selecting: selecting, selected: $selected,
                              active: preview == nil && library.editor == nil && !batch && !batchStamp && !export && !friendPicks,
                              loading: false, canPage: false, camera: camera,
                              show: { openingImage = $1; preview = $0 }, more: {}, reload: nil)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if selecting {
                    if chosen.isEmpty {
                        Text("横向滑动选片，停在边缘继续滚动").smallCaption().frame(height: 36).padding(.bottom, 9)
                    } else { selectionTools(chosen) }
                } else if library.canUndo {
                    Button("撤销上次批量调整") { undoConfirm = true }.font(.subheadline).padding(.bottom, 12)
                }
            }
        }
        .fullScreenCover(item: $preview, onDismiss: {
            openingImage = nil
            if !selected.isEmpty { selecting = true }
            if let pendingEdit { library.editor = pendingEdit; self.pendingEdit = nil }
        }) { photo in
            AlbumLightbox(file: photo, image: openingImage, items: list.map(AlbumPhoto.local), selected: $selected,
                          more: {}) { pendingEdit = $0.shot }
        }
        .fullScreenCover(isPresented: $reviewing) {
            BurstView(shots: selecting ? chosen : list) { result in
                selected = result
                selecting = true
            }
        }
        .sheet(isPresented: $friendPicks) {
            FriendPicksView(shots: list) { ids in
                selected = ids
                selecting = true
            }
        }
        .sheet(isPresented: $export) { ExportView(shots: chosen) }
        .sheet(isPresented: $batch) {
            BatchView(shots: chosen) { selecting = false; selected.removeAll() }
        }
        .sheet(isPresented: $batchStamp) {
            BatchMarkView(shots: chosen) { selecting = false; selected.removeAll() }
        }
        .confirmationDialog("仅移除\(Brand.name)内的 \(chosen.count) 份原片和调整记录。未另存的文件将无法恢复，系统照片和相机存储卡不受影响。",
                            isPresented: $remove, titleVisibility: .visible) {
            Button("从\(Brand.name)移除", role: .destructive) {
                do { try library.remove(Set(chosen.map(\.id))); selecting = false; selected.removeAll() }
                catch { library.alert = error.localizedDescription }
            }
        }
        .confirmationDialog("恢复上一次批量调整前的配方？", isPresented: $undoConfirm, titleVisibility: .visible) {
            Button("撤销批量调整") { library.restoreBatch() }
        }
        .sheet(isPresented: $datePicker) {
            NavigationStack {
                DatePicker("选择拍摄日期", selection: Binding(get: { chosenDay ?? Date() }, set: { chosenDay = $0 }), displayedComponents: .date)
                    .datePickerStyle(.graphical).padding()
                    .navigationTitle("拍摄日期").navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("不限") { chosenDay = nil; datePicker = false } }
                        ToolbarItem(placement: .confirmationAction) { Button("确定") { if chosenDay == nil { chosenDay = Date() }; datePicker = false } }
                    }
            }.presentationDetents([.medium, .large])
        }
    }

    private func heading(list: [Shot]) -> some View {
        HStack(spacing: 5) {
            if selecting {
                Text("已选 \(selected.count) 张").font(.title2.bold()).minimumScaleFactor(0.75).lineLimit(1)
                Spacer()
                Button("智能选片") { reviewing = true }
                    .font(.subheadline.weight(.medium)).foregroundStyle(Color.gold)
                    .disabled(selected.isEmpty)
                Button("取消") { selecting = false; selected.removeAll() }
                    .font(.subheadline.weight(.medium)).padding(.horizontal, 16).frame(height: 38)
                    .background(Color.tile, in: Capsule()).frame(minHeight: 44)
                Button(selected.count == list.count ? "取消全选" : "全选") {
                    selected = selected.count == list.count ? [] : Set(list.map { $0.id.uuidString })
                }.font(.subheadline).padding(.horizontal, 8).frame(height: 44)
            } else {
                Text("图库").font(.title2.bold())
                Text("\(list.count)").font(.subheadline.monospacedDigit()).foregroundStyle(Color.subtle)
                Spacer()
                if library.shots.isEmpty && !library.movies.isEmpty {
                    Button("视频 \(library.movies.count)") { routes.panel = .videos }.foregroundStyle(Color.gold)
                }
                if !library.shots.isEmpty {
                    Button("选择") { selecting = true }
                        .font(.subheadline.weight(.medium)).padding(.horizontal, 15).frame(height: 38)
                        .background(Color.tile, in: Capsule()).frame(minHeight: 44)
                        .disabled(list.isEmpty)
                    RoundButton(symbol: "magnifyingglass", label: "搜索图库") { searching.toggle(); query = "" }
                    Menu {
                        Button("好友选片", systemImage: "person.2") { friendPicks = true }
                            .disabled(list.isEmpty)
                        Picker("排列", selection: $order) { ForEach(Order.allCases, id: \.self) { Text($0.rawValue) } }
                        Picker("每行", selection: $columns) { ForEach([2, 3, 4, 5], id: \.self) { Text("\($0) 列") } }
                        Picker("评级", selection: $minimumRating) {
                            Text("全部评级").tag(0)
                            ForEach(1...5, id: \.self) { Text("至少 \($0) 星") }
                        }
                        Button("按日期筛选", systemImage: "calendar") { datePicker = true }
                    } label: { Image(systemName: "slider.horizontal.3").foregroundStyle(.white).frame(width: 39, height: 39).background(Color.tile, in: Circle()) }
                    .accessibilityLabel("筛选与排序")
                }
                RoundButton(symbol:"externaldrive", label:"空间与备份") { routes.panel = .storage }
                RoundButton(symbol: "plus", label: "导入照片", accent: true) { routes.showSources = true }
            }
        }.frame(height: 44).padding(.horizontal, 18).padding(.top, 12)
    }

    @ViewBuilder private func filters(canReview: Bool) -> some View {
        if searching {
            HStack {
                TextField("文件名、相机、镜头或拍摄参数", text: $query).autocorrectionDisabled()
                Button("清除") { query = ""; searching = false }
            }.font(.subheadline).padding(12).panel(radius: 12).padding(.horizontal, 16)
        }
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                if let chosenDay {
                    Button { self.chosenDay = nil } label: { Tag(text: chosenDay.formatted(date: .numeric, time: .omitted) + " ×", active: true) }
                }
                if minimumRating > 0 {
                    Button { minimumRating = 0 } label: { Tag(text: "≥ \(minimumRating) 星 ×", active: true) }
                }
                Button { reviewing = true } label: {
                    Label("智能选片",systemImage:"sparkles").font(.system(size:13,weight:.medium))
                        .padding(.horizontal,12).frame(height:35).foregroundStyle(Color.gold)
                        .background(Color.tile,in:Capsule())
                }.disabled(!canReview)
                if !library.movies.isEmpty {
                    Button { routes.panel = .videos } label: {
                        Tag(text:"视频 \(library.movies.count)", inset: 10)
                    }
                }
                ForEach(Filter.allCases, id: \.self) { f in
                    Button { filter = f } label: { Tag(text: f.rawValue, active: filter == f, inset: 10) }
                }
            }.padding(.horizontal, 16)
        }
    }

    private func selectionTools(_ chosen: [Shot]) -> some View {
        HStack {
            Button { batch = true } label: { Label("调色", systemImage: "slider.horizontal.3") }
            Spacer()
            Button { batchStamp = true } label: { Label("水印", systemImage: "signature") }
            Spacer()
            let allFavorites = chosen.allSatisfy(\.favorite)
            Button {
                do { try library.update(Set(chosen.map(\.id))) { $0.favorite = !allFavorites }; selecting = false; selected.removeAll() }
                catch { library.alert = error.localizedDescription }
            } label: { Label(allFavorites ? "取消收藏" : "收藏", systemImage: allFavorites ? "heart.slash" : "heart") }
            Spacer()
            Button { export = true } label: { Label("导出", systemImage: "square.and.arrow.up") }
            Spacer()
            Button(role: .destructive) { remove = true } label: { Image(systemName: "trash").frame(width: 33, height: 36) }
                .accessibilityLabel("移除所选")
        }.font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 15).padding(.bottom, 9)
    }
}

struct BatchView: View {
    let shots: [Shot]
    let done: () -> Void
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var grade: Grade?
    @State private var group = FilmGroup.picks
    @AppStorage("pinnedFilms") private var pinned = ""
    @State private var full = false
    @State private var useCopy = false
    @State private var smartBatch = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                ScrollView {
                    if let first = shots.first {
                        VStack(alignment: .leading, spacing: 14) {
                            if library.copied != nil {
                                Button { useCopy = true; grade = library.copied?.grade } label: {
                                    Label("粘贴已复制的配方", systemImage: useCopy ? "checkmark.circle.fill" : "doc.on.clipboard")
                                }
                                if useCopy { Toggle("包括 RAW 参数、构图、边框及水印", isOn: $full).font(.subheadline) }
                            }
                            Button { grade = Grade(auto: true); useCopy = false; full = false } label: {
                                Label("逐张自动优化", systemImage: grade == Grade(auto: true) && !useCopy ? "checkmark.circle.fill" : "wand.and.stars")
                            }
                            if !library.smartLooks.isEmpty || shots.contains(where: { $0.recipe.grade.smart != nil }) {
                                Button { smartBatch = true } label: {
                                    Label("个人滤镜 · 批量预览", systemImage: "rectangle.stack")
                                }
                            }
                            FilmCategories(selected: $group).padding(.horizontal, -15)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 16) {
                                if group == .personal {
                                    ForEach(library.looks) { look in thumb(first, look.grade, look.name) }
                                }
                                thumb(first, Grade(), "无滤镜")
                                ForEach(group.choices(pinned: pinned)) { film in
                                    thumb(first, Grade(film: film, strength: film.startingStrength), film.rawValue)
                                }
                            }
                        }.padding()
                    }
                }
                Text(grade == Grade(auto: true) && !useCopy ? "逐张分析光线，保留已有的滤镜、调节和构图。" :
                        full ? "将覆盖所选照片的全部编辑参数。" : "替换调色设置，保留每张照片的 RAW 参数、构图和水印。").smallCaption()
                Button("应用到 \(shots.count) 张") {
                    guard let grade else { return }
                    let recipe = useCopy ? (library.copied ?? Recipe(grade: grade)) : Recipe(grade: grade)
                    do {
                        let ids = Set(shots.map(\.id))
                        if grade == Grade(auto: true) && !useCopy {
                            try library.optimize(ids)
                        } else { try library.apply(recipe, to: ids, full: full) }
                        done()
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }.buttonStyle(GoldButton()).disabled(grade == nil).padding(.horizontal)
            }.padding(.bottom)
                .navigationTitle("批量调色").navigationBarTitleDisplayMode(.inline)
                .sheet(isPresented: $smartBatch) {
                    SmartBatchView(shots: shots) {
                        smartBatch = false
                        done()
                        dismiss()
                    }
                }
                .toolbar { Button("取消") { dismiss() } }
                .alert("保存失败", isPresented: .showing($error)) { Button("好") {} } message: { Text(error ?? "") }
        }
    }

    private func thumb(_ first: Shot, _ settings: Grade, _ title: String) -> some View {
        Button { grade = settings; full = false; useCopy = false } label: {
            StyleThumb(shot: first, recipe: Recipe(raw: first.recipe.raw, grade: settings, crop: first.recipe.crop),
                       title: title, active: !useCopy && grade == settings)
        }
    }
}
