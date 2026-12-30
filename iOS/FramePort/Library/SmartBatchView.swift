import SwiftUI

struct SmartBatchView: View {
    let shots: [Shot]
    let done: () -> Void
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var selected: SmartLook?
    @State private var error: String?
    @State private var ready = false
    @State private var eligible: [Shot] = []
    @State private var skipped: [String] = []
    @State private var excluded = Set<UUID>()

    private var included: [Shot] { eligible.filter { !excluded.contains($0.id) } }

    private func sample(_ shot: Shot) -> Shot {
        var result = shot
        if !excluded.contains(shot.id) { result.recipe.grade.smart = selected }
        return result
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !ready {
                            ProgressView("正在选取代表照片…").frame(maxWidth: .infinity, minHeight: 145)
                        } else if !eligible.isEmpty {
                            Text("点照片排除或重新加入，左右滑动查看更多。").smallCaption()
                            previews
                        }
                        if !skipped.isEmpty {
                            DisclosureGroup("将跳过 \(skipped.count) 张不可编辑照片") {
                                ForEach(Array(skipped.enumerated()), id: \.offset) { _, message in
                                    Text(message).smallCaption().frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }.font(.subheadline)
                        }
                        Text("只替换智能效果，保留每张照片的调节、原滤镜、裁切和水印。").smallCaption()
                        ForEach(library.smartLooks, id: \.name) { look in
                            Button { selected = look } label: {
                                HStack {
                                    Text(look.name).lineLimit(1)
                                    Spacer()
                                    Text("\(look.strength)%").foregroundStyle(Color.subtle)
                                    Image(systemName: look == selected ? "checkmark.circle.fill" : "circle")
                                }.padding().panel(radius: 14)
                            }
                        }
                        if eligible.contains(where: { $0.recipe.grade.smart != nil }) {
                            Button("移除智能效果") { selected = nil }.padding(.vertical, 8)
                        }
                    }.padding()
                }
                Button((selected == nil ? "移除效果 · " : "应用到 ") + "\(included.count) 张") {
                    do {
                        let ids = Set(included.map(\.id))
                        try library.applySmart(selected, to: ids)
                        done()
                    } catch { self.error = error.localizedDescription }
                }.buttonStyle(GoldButton()).padding(.horizontal)
                    .disabled(!ready || included.isEmpty || (selected == nil && !included.contains { $0.recipe.grade.smart != nil }))
            }.padding(.bottom)
                .navigationTitle("个人滤镜 · 批量预览").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("取消") { dismiss() } }
                .task { await prepare() }
                .alert("保存失败", isPresented: .showing($error)) { Button("好") {} } message: { Text(error ?? "") }
        }
    }

    private var previews: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 12) {
                ForEach(eligible) { shot in
                    let enabled = !excluded.contains(shot.id)
                    Button {
                        if enabled { excluded.insert(shot.id) }
                        else { excluded.remove(shot.id) }
                    } label: {
                        VStack(spacing: 6) {
                            PhotoTile(shot: sample(shot))
                                .frame(width: 102, height: 126).clipShape(.rect(cornerRadius: 10))
                                .overlay(alignment: .topTrailing) {
                                    Image(systemName: enabled ? "checkmark.circle.fill" : "circle")
                                        .font(.title3).foregroundStyle(enabled ? Color.gold : .white)
                                        .background(.black.opacity(0.55), in: Circle()).padding(6)
                                }
                            Text(enabled ? shot.name : "已排除").lineLimit(1).font(.caption)
                                .foregroundStyle(enabled ? Color.white : .subtle).frame(width: 100)
                        }
                    }.accessibilityLabel(shot.name).accessibilityValue(enabled ? "已选" : "已排除")
                }
            }
        }.frame(height: 155)
    }

    private func prepare() async {
        guard !ready else { return }
        selected = library.smartLooks.first
        let candidates = shots
        let result = await Task.detached(priority: .userInitiated) {
            var ok = [Shot](), notes = [String]()
            for shot in candidates {
                if let reason = shot.smartSkipReason { notes.append(shot.name + " · " + reason) }
                else { ok.append(shot) }
            }
            return (ok, notes)
        }.value
        guard !Task.isCancelled else { return }
        eligible = await RenderEngine.shared.representatives(result.0)
        skipped = result.1
        ready = true
    }
}

private extension RenderEngine {
    // 从有限样本中先展示人像、亮片、暗片。不逐张显影整组 RAW，所有可用照片都可继续浏览。
    func representatives(_ shots: [Shot]) -> [Shot] {
        guard shots.count > 3 else { return shots }
        var samples = [(Shot, SmartAnalysis)]()
        for shot in shots.prefix(9) {
            if Task.isCancelled { return shots }
            var recipe = shot.recipe
            if shot.raw { recipe.raw.cameraPreview = true }
            if let stats = try? analyze(shot, recipe: recipe) { samples.append((shot, stats)) }
        }
        var first = [Shot]()
        if let index = samples.firstIndex(where: { $0.1.scene == .portrait }) {
            first.append(samples.remove(at: index).0)
        }
        samples.sort { $0.1.levels[1] < $1.1.levels[1] }
        if let bright = samples.popLast() { first.append(bright.0) }
        if let dark = samples.first { first.append(dark.0) }
        let ids = Set(first.map(\.id))
        return first + shots.filter { !ids.contains($0.id) }
    }
}
