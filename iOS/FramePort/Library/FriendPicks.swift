import SwiftUI
import UniformTypeIdentifiers

// 清单只在当前筛选范围内按完整文件名匹配。保留扩展名，避免把配对 JPEG 当成 NEF。
struct FriendPicks {
    private static let limit = 65_536
    private(set) var matches = [Shot]()
    private(set) var missing = [String]()
    private(set) var ambiguous = [String]()
    var ids: Set<String> { Set(matches.map { $0.id.uuidString }) }

    private static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespaces).precomposedStringWithCanonicalMapping.lowercased()
    }

    private static func isFilename(_ name: String) -> Bool {
        !key(name).isEmpty && name != "." && name != ".." &&
            !name.contains("/") && !name.contains("\\") && !name.contains("\u{FEFF}") &&
            name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
    }

    static func text(for shots: [Shot]) throws -> String {
        var names = [String]()
        var keys = Set<String>()
        var length = 0
        for shot in shots {
            guard isFilename(shot.name) else { throw Note("文件名含有路径或换行，请取消勾选后重试。") }
            guard keys.insert(key(shot.name)).inserted else { throw Note("所选照片有重名，请分开复制。") }
            length += shot.name.utf16.count + (names.isEmpty ? 0 : 1)
            guard length <= limit else { throw Note("清单过长，请分批复制。") }
            names.append(shot.name)
        }
        guard !names.isEmpty else { throw Note("请先选择照片。") }
        return names.joined(separator: "\n")
    }

    init(_ text: String, in shots: [Shot]) throws {
        guard text.utf16.count <= Self.limit else { throw Note("清单过长，请分批匹配。") }
        let grouped = Dictionary(grouping: shots.filter { Self.isFilename($0.name) }) { Self.key($0.name) }
        var seen = Set<String>()
        let input = text.hasPrefix("\u{FEFF}") ? text.dropFirst() : text[...]
        for raw in input.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let key = Self.key(line)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            guard let candidates = grouped[key] else { missing.append(line); continue }
            if candidates.count == 1 { matches.append(candidates[0]) }
            else { ambiguous.append(line) }
        }
        guard !seen.isEmpty else { throw Note("请先输入完整文件名，每行一个。") }
    }
}

struct FriendPicksView: View {
    let shots: [Shot]
    let select: (Set<String>) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var result: FriendPicks?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let result {
                    if !result.ambiguous.isEmpty {
                        Section("重名 \(result.ambiguous.count) 项 · 请先缩小图库范围") {
                            ForEach(result.ambiguous, id: \.self) { Text($0) }
                        }
                    }
                    if !result.missing.isEmpty {
                        Section("当前列表找不到 \(result.missing.count) 项") {
                            ForEach(result.missing, id: \.self) { Text($0) }
                        }
                    }
                    Section("匹配 \(result.matches.count) 张 · 仅勾选，不改评级和调色") {
                        ForEach(result.matches) { shot in
                            HStack(spacing: 12) {
                                PhotoTile(shot: shot).frame(width: 52, height: 52).clipShape(.rect(cornerRadius: 7))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(shot.name)
                                    Text(shot.dateLabel).smallCaption()
                                }
                            }
                        }
                    }
                    Button("修改清单") { self.result = nil }
                } else {
                    Section {
                        TextEditor(text: $input)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                            .frame(minHeight: 148).accessibilityLabel("选片清单")
                    } header: {
                        Text("粘贴文件名，每行一个，含扩展名")
                    } footer: {
                        Text("仅匹配当前列表的 \(shots.count) 张照片。重名或找不到的会跳过。好友可在「导出」中复制选片清单。")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 0) {
                    if let error { Text(error).font(.footnote).foregroundStyle(.orange).padding(.horizontal) }
                    Button(result.map { "确认选中 \($0.matches.count) 张" } ?? "预览匹配结果") {
                        do {
                            let checked = try FriendPicks(input, in: shots)
                            // 匹配期间可能收到新的同名文件。任何变化都必须重新确认。
                            if let result, !checked.matches.isEmpty, result.ids == checked.ids {
                                select(checked.ids)
                                dismiss()
                            } else {
                                error = result == nil ? nil : "图库已变化，请重新核对。"
                                result = checked
                            }
                        } catch { self.error = error.localizedDescription }
                    }.buttonStyle(GoldButton()).padding()
                        .disabled(result?.matches.isEmpty ?? input.isEmpty)
                }
            }
            .navigationTitle("好友选片").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("取消") { dismiss() } }
        }
    }
}

struct CopyPicksButton: View {
    let shots: [Shot]
    @State private var info: String?

    var body: some View {
        Section {
            Button {
                do {
                    let text = try FriendPicks.text(for: shots)
                    UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: text]], options: [.localOnly: true])
                    info = "已复制 \(shots.count) 个文件名"
                } catch { info = error.localizedDescription }
            } label: { Label("复制选片清单", systemImage: "doc.on.doc") }
        } footer: { Text(info ?? "只复制原文件名。收到清单后，在图库的「筛选与排序」中打开「好友选片」。") }
    }
}
