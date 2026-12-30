import UIKit
import Combine

struct PreviewRequest: Equatable {
    let recipe: Recipe
    let live: Bool
    let cropping: Bool

    init(recipe: Recipe, live: Bool, cropping: Bool = false) {
        var render = recipe
        if cropping {
            // 选框只是交互层。移动框时复用整张已调色的图，离开裁切工具再输出成片。
            render.crop = Framing(turns: recipe.crop.turns, mirror: recipe.crop.mirror,
                                  straight: recipe.crop.straight, keystone: recipe.crop.keystone)
            render.cameraMark = nil
            render.border = .off
            render.showDate = false
            render.text = ""
        }
        self.recipe = render
        self.live = live
        self.cropping = cropping
    }
}

@MainActor
final class PreviewController: ObservableObject {
    @Published private(set) var image: UIImage?
    @Published private(set) var rendering = false
    @Published private(set) var failure: String?
    @Published private(set) var autoCaption: String?
    private(set) var displayed: PreviewRequest?
    private let engine = RenderEngine()
    private var pending: PreviewRequest?
    private var worker: Task<Void, Never>?

    // 同一时刻只有一个渲染任务和一个待处理值。拖动中持续显示已经完成的帧，避免
    // 频繁取消导致永远没有一帧可显示。松手后的最后一个请求始终以高清分辨率完成。
    func request(_ frame: PreviewRequest, for photo: Shot) {
        pending = frame
        guard worker == nil else { return }
        if !frame.live { rendering = true }
        worker = Task(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            defer {
                if !Task.isCancelled {
                    self.rendering = false
                    self.worker = nil
                }
            }
            while !Task.isCancelled, let request = self.pending {
                self.pending = nil
                do {
                    let image = try await self.engine.render(photo, request.recipe, limit: request.live ? 816 : 1632, live: request.live)
                    let caption = try await self.engine.optimization(for: photo, recipe: request.recipe, live: request.live)?.caption
                    try Task.checkCancellation()
                    if let newer = self.pending, newer.cropping != request.cropping || !newer.live { continue }
                    self.displayed = request
                    if caption != self.autoCaption { self.autoCaption = caption }
                    self.image = image
                    if self.failure != nil { self.failure = nil }
                } catch {
                    if !Task.isCancelled && self.pending == nil { self.failure = error.localizedDescription }
                }
            }
        }
    }

    func stop() {
        worker?.cancel()
        worker = nil
        pending = nil
        rendering = false
    }
}
