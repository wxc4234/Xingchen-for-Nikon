import SwiftUI

struct FilmCategories: View {
    @Binding var selected: FilmGroup

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 21) {
                    ForEach(FilmGroup.allCases, id: \.self) { group in
                        Button { selected = group } label: {
                            VStack(spacing: 4) {
                                Text(group.rawValue).font(.system(size: 14, weight: selected == group ? .semibold : .regular))
                                    .foregroundStyle(selected == group ? Color.gold : Color.subtle)
                                Capsule().fill(selected == group ? Color.gold : Color.clear).frame(width: 16, height: 2)
                            }.frame(minWidth: 34, minHeight: 34).contentShape(Rectangle())
                        }
                        .id(group)
                        .accessibilityIdentifier("films-" + group.rawValue)
                        .accessibilityAddTraits(selected == group ? .isSelected : [])
                    }
                }.padding(.horizontal, 16)
            }
            .onAppear { proxy.scrollTo(selected, anchor: .center) }
            .onChange(of: selected) { _, group in withAnimation(.easeInOut(duration: 0.16)) { proxy.scrollTo(group, anchor: .center) } }
        }.frame(height: 35)
    }
}

struct FilmBrowser: View {
    let shot: Shot
    let recipe: Recipe
    @Binding var group: FilmGroup
    @Binding var importing: Bool
    @Binding var alert: String?
    let change: ((inout Recipe) -> Void) -> Void
    @EnvironmentObject private var library: Library
    @AppStorage("pinnedFilms") private var pinned = ""

    private var favorites: [Film] {
        FilmGroup.favorites(pinned)
    }

    private func pin(_ film: Film) {
        var list = favorites
        if list.contains(film) {
            list.removeAll { $0 == film }
            library.toast("已取消收藏")
        } else {
            list.insert(film, at: 0)
            library.toast("已放到常用滤镜最前面")
        }
        pinned = list.map(\.rawValue).joined(separator: "|")
    }

    private func sample(_ film: Film) -> Recipe {
        var preview = recipe
        preview.grade.film = film
        preview.grade.cubeID = nil
        preview.grade.strength = film.startingStrength
        preview.border = .off
        preview.cameraMark = nil
        preview.text = ""
        preview.showDate = false
        return preview
    }

    private func sample(_ look: SmartLook) -> Recipe {
        var grade = recipe.grade
        grade.smart = look
        return Recipe(raw: recipe.raw, grade: grade, crop: recipe.crop)
    }

    var body: some View {
        VStack(spacing: 4) {
            FilmCategories(selected: $group)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    choice(.neutral)
                    if group == .personal {
                        ForEach(library.smartLooks, id: \.name) { look in
                            let selected = recipe.grade.smart?.name == look.name && look.samePalette(as: recipe.grade.smart)
                            Button {
                                change { $0.grade.smart = look }
                                library.toast("已套用，可在「智能出片」调整强度")
                            } label: {
                                StyleThumb(shot: shot, recipe: sample(look), title: look.name, active: selected, compact: true)
                            }.accessibilityLabel("个人滤镜" + look.name)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                        ForEach(library.looks) { look in
                            Button { change { $0.grade = look.grade } } label: {
                                StyleThumb(shot: shot, recipe: Recipe(raw: recipe.raw, grade: look.grade, crop: recipe.crop),
                                           title: look.name, active: recipe.grade == look.grade, compact: true)
                            }.contextMenu {
                                Button("移除预设", role: .destructive) {
                                    do { try library.removeLook(look.id) } catch { alert = error.localizedDescription }
                                }
                            }
                        }
                        Button { importing = true } label: {
                            VStack(spacing: 6) {
                                Image(systemName: "plus").frame(width: 65, height: 57).panel(radius: 11)
                                Text("导入 LUT").font(.caption)
                            }
                        }
                    }
                    ForEach(group.choices(pinned: pinned)) { film in choice(film) }
                    if group == .personal {
                        Link(destination: URL(string: "https://imagingcloud.nikon.com.cn/")!) {
                            VStack(spacing: 6) {
                                Image(systemName: "arrow.up.right.square").frame(width: 65, height: 57).panel(radius: 11)
                                Text("尼康云创").font(.caption)
                            }
                        }.accessibilityLabel("在浏览器打开尼康云创官网")
                    }
                }.padding(.horizontal, 15)
            }.frame(height: 85).id(group)
        }
    }

    private func choice(_ film: Film) -> some View {
        let grade = recipe.grade
        let selected = grade.cubeID == nil && grade.film == film
        return Button {
            change { $0.grade.film = film; $0.grade.cubeID = nil; $0.grade.strength = film.startingStrength }
        } label: {
            StyleThumb(shot: shot, recipe: sample(film), title: film == .neutral ? "无滤镜" : film.rawValue,
                       active: selected, compact: true)
                .overlay(alignment: .topTrailing) {
                    if favorites.contains(film) {
                        Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(Color.gold)
                            .padding(4).background(.black.opacity(0.55), in: Circle()).padding(3)
                    }
                }
        }
        .accessibilityLabel(film == .neutral ? "无滤镜" : film.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            if film != .neutral {
                Button(favorites.contains(film) ? "取消收藏" : "收藏到常用", systemImage: "star") { pin(film) }
                Button("按完整强度应用", systemImage: "circle.lefthalf.filled") {
                    change { $0.grade.film = film; $0.grade.cubeID = nil; $0.grade.strength = 1 }
                }
            }
        }
    }
}
