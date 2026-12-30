import SwiftUI

extension RenderEngine {
    // 与 Android 一致，比较机内预览，缺少预览时回退到默认显影。已有的 RAW 调节不参与评分。
    func reviewFrame(_ shot: Shot, limit: Int) throws -> (source: Shot, image: UIImage) {
        var original = shot
        original.recipe = Recipe()
        if shot.raw {
            original.recipe.raw.cameraPreview = true
            if let image = try? render(original, original.recipe, limit: limit) { return (original, image) }
            try Task.checkCancellation()
            original.recipe = Recipe()
        }
        return (original, try render(original, original.recipe, limit: limit))
    }
}

struct BurstView: View {
    let shots: [Shot]
    let choose: (Set<String>) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var finished = 0
    @State private var entries = [FrameReview]()
    @State private var together = false
    @State private var groups = [[FrameReview]]()
    @State private var recommended = Set<UUID>()
    @State private var picked = Set<UUID>()
    @State private var preview: FrameReview?

    var body: some View {
        VStack(spacing:12) {
            HStack {
                Button("取消") { dismiss() }.frame(minHeight:44)
                Spacer()
                Text("智能选片").font(.headline)
                Spacer()
                Button("勾选 \(picked.count)") {
                    choose(Set(picked.map(\.uuidString))); dismiss()
                }.disabled(picked.isEmpty).foregroundStyle(picked.isEmpty ? Color.subtle : Color.gold)
                    .accessibilityIdentifier("review-pick")
            }.padding(.horizontal,18).padding(.top,6)
            if entries.isEmpty {
                Spacer()
                ProgressView("正在本机分析 \(finished) / \(shots.count)",value:Double(finished),total:Double(max(1,shots.count)))
                    .padding(.horizontal,32)
                Text("分析原片预览，不更改调色或星级").smallCaption()
                Spacer()
            } else {
                Picker("分组",selection:$together) {
                    Text("自动分组").tag(false)
                    Text("作为一组比较").tag(true)
                }.pickerStyle(.segmented).padding(.horizontal,16)
                    .onChange(of:together) { _, _ in regroup() }
                Text(together ? "整组按清晰度、曝光和眼部状态排序" : "同机型、相邻 2 秒内且画面相似的照片归为连拍")
                    .font(.footnote).foregroundStyle(Color.subtle)
                HStack {
                    Text(recommended.isEmpty ? "暂无可比的连拍组" : "\(recommended.count) 组推荐")
                        .font(.subheadline.bold())
                    Spacer()
                    if !picked.isEmpty { Button("清空") { picked.removeAll() } }
                    Button("只选推荐") { picked = recommended }.disabled(recommended.isEmpty)
                        .foregroundStyle(recommended.isEmpty ? Color.subtle : Color.gold)
                }.font(.subheadline).padding(.horizontal,18)
                ScrollView {
                    LazyVStack(spacing:9) {
                        ForEach(groups.indices,id:\.self) { i in
                            let cluster = groups[i]
                            if cluster.count > 1 {
                                heading((together ? "选中照片" : "连拍 \(i+1)")+" · \(cluster.count) 张")
                            } else if i==0 || groups[i-1].count>1 { heading("单张 · 逐张检查") }
                            ForEach(cluster) { item in
                                ReviewRow(item:item,picked:$picked,recommended:$recommended,preview:$preview)
                            }
                        }
                    }.padding(.horizontal,14).padding(.bottom,16)
                }
                Text("点照片放大检查 · 闭眼判断仅作提示 · 勾选不会删片")
                    .font(.caption).foregroundStyle(Color.subtle).padding(.bottom,10)
            }
        }
        .background(Color.ink.ignoresSafeArea()).preferredColorScheme(.dark)
        .task { await analyze() }
        .fullScreenCover(item:$preview) { item in ReviewDetail(item:item) }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.subheadline.bold()).frame(maxWidth:.infinity,alignment:.leading).padding(.top,7)
    }



    private func regroup() {
        groups = FrameReview.groups(entries,together:together)
        recommended = FrameReview.suggestions(groups)
    }

    private func analyze() async {
        guard entries.isEmpty else { return }
        let engine = RenderEngine()
        var result = [FrameReview]()
        for (i,shot) in shots.enumerated() {
            if Task.isCancelled { return }
            do {
                let preview = try await engine.reviewFrame(shot, limit: 800).image
                guard let image = preview.cgImage else { throw Note("没有预览") }
                let item = try await Task.detached(priority:.userInitiated) {
                    try FrameReview.analyze(shot,image:image)
                }.value
                result.append(item)
            } catch { result.append(.unreadable(shot)) }
            finished = i+1
        }
        entries = result
        regroup()
    }
}

private struct ReviewRow: View {
    let item: FrameReview
    @Binding var picked: Set<UUID>
    @Binding var recommended: Set<UUID>
    @Binding var preview: FrameReview?
    var body: some View {
        let on = picked.contains(item.id)
        HStack(spacing:10) {
            Button { preview = item } label: {
                ReviewPhoto(item:item).frame(width:86,height:98).clipShape(RoundedRectangle(cornerRadius:9))
            }.disabled(!item.readable).accessibilityLabel("放大"+item.shot.name)
            VStack(alignment:.leading,spacing:6) {
                if recommended.contains(item.id) {
                    Text("推荐").foregroundStyle(Color.gold).font(.caption.bold())
                }
                Text(item.shot.name).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
                if item.readable {
                    Text(item.summary).font(.caption).foregroundStyle(Color.subtle).lineLimit(1).minimumScaleFactor(0.8)
                }
                Text(item.eyeLabel).font(.caption).foregroundStyle(item.closed>0 ? Color.orange : Color.subtle)
            }
            Spacer(minLength:0)
            Button {
                if on { picked.remove(item.id) } else { picked.insert(item.id) }
            } label: {
                Image(systemName:on ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(on ? Color.gold : Color.subtle).frame(width:38,height:48)
            }.accessibilityLabel((on ? "取消勾选" : "勾选")+item.shot.name)
        }.padding(9).background(Color.panel,in:RoundedRectangle(cornerRadius:15))
    }
}

private struct ReviewPhoto: View {
    let item: FrameReview
    @State private var picture: UIImage?
    var body: some View {
        ZStack {
            Color.tile
            if let picture { Image(uiImage:picture).resizable().scaledToFit() }
            else { Image(systemName:"photo").foregroundStyle(Color.subtle) }
        }
        .task(id:item.id) {
            picture = nil
            let shot = item.shot
            if item.readable { picture = try? await RenderEngine.shared.reviewFrame(shot, limit: 250).image }
        }
    }
}

private struct ReviewDetail: View {
    let item: FrameReview
    @Environment(\.dismiss) private var dismiss
    @State private var frame: (source: Shot, image: UIImage)?
    @State private var failed = false

    var body: some View {
        Group {
            if let frame { ZoomView(shot: frame.source, image: frame.image, original: nil) }
            else {
                VStack {
                    if failed { Text("原片暂时无法读取，请检查文件后重试") }
                    else { ProgressView() }
                    Button("返回") { dismiss() }.padding()
                }
            }
        }.task {
            do { frame = try await RenderEngine.shared.reviewFrame(item.shot, limit: 1400) }
            catch { if !Task.isCancelled { failed = true } }
        }
    }
}
