import SwiftUI
import UIKit

// 两个相册使用相同的稳定标识、选择手势和大图交互。机身对象键与图库 UUID 分开存放。
enum AlbumPhoto: Identifiable {
    case remote(CameraFile)
    case local(Shot)

    var file: CameraFile? { if case .remote(let value) = self { return value }; return nil }
    var shot: Shot? { if case .local(let value) = self { return value }; return nil }
    var id: String {
        switch self {
        case .remote(let file): file.key
        case .local(let shot): shot.id.uuidString
        }
    }
    var name: String { file?.name ?? shot?.name ?? "" }
    var date: Date? { file?.date ?? shot?.date ?? shot?.added }
    var bytes: Int64 { shot?.bytes ?? Int64(file?.size ?? 0) }
    var ext: String { file?.ext ?? shot?.ext.uppercased() ?? "" }
    var subtitle: String {
        guard let shot else { return ext }
        return [shot.raw ? "RAW" : shot.origin == .sample ? "样片" : nil,
                shot.recipe != Recipe() ? "已调" : nil,
                shot.stars > 0 ? "★\(shot.stars)" : nil].compactMap { $0 }.joined(separator: " ")
    }
}

// 每次拖动基于起点时的快照计算。划回去会恢复原选择，不会把之前单独勾选的照片反选。
struct CardRangeSelection<ID: Hashable> {
    let start: ID
    let initial: Set<ID>

    func selection(ids: [ID], through end: Int) -> Set<ID>? {
        guard let first = ids.firstIndex(of: start), ids.indices.contains(end) else { return nil }
        let range = ids[min(first, end)...max(first, end)]
        return initial.contains(start) ? initial.subtracting(range) : initial.union(range)
    }

    static func velocity(y: CGFloat, height: CGFloat) -> CGFloat {
        let margin = min(68, height * 0.22)
        guard margin > 0 else { return 0 }
        if y < margin { return -min(1, (margin - y) / margin) * 740 }
        if y > height - margin { return min(1, (y - height + margin) / margin) * 740 }
        return 0
    }
}

private final class AlbumTile: UICollectionViewCell {
    let picture = UIImageView()
    let badge = UILabel()
    let tick = UIImageView()
    var key: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        backgroundColor = UIColor(Color.panel)
        picture.contentMode = .scaleAspectFill
        picture.clipsToBounds = true
        tick.contentMode = .scaleAspectFit
        tick.backgroundColor = .black.withAlphaComponent(0.5)
        tick.layer.cornerRadius = 11
        badge.font = .systemFont(ofSize: 10, weight: .bold)
        badge.textColor = .white
        badge.backgroundColor = .black.withAlphaComponent(0.6)
        badge.layer.cornerRadius = 4
        badge.clipsToBounds = true
        badge.textAlignment = .center
        [picture, badge, tick].forEach { contentView.addSubview($0) }
        contentView.layer.borderColor = UIColor(Color.gold).cgColor
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        picture.frame = contentView.bounds
        tick.frame = CGRect(x: bounds.width - 28, y: 6, width: 22, height: 22)
        badge.frame = CGRect(x: 6, y: bounds.height - 24, width: min(bounds.width - 12, badge.intrinsicContentSize.width + 10), height: 18)
    }

    func configure(_ file: AlbumPhoto, cached: UIImage?, selecting: Bool, selected: Bool, saved: Bool) {
        if key != file.id || picture.image == nil {
            picture.contentMode = .scaleAspectFill
            picture.image = cached ?? file.file?.thumb.flatMap { UIImage(data: $0) }
        } else if let cached { picture.image = cached }
        key = file.id
        let liked = file.shot?.favorite == true && !selecting
        tick.isHidden = !selecting && !selected && !liked
        tick.image = UIImage(systemName: liked ? "heart.fill" : selected ? "checkmark.circle.fill" : "circle")
        tick.tintColor = selected || liked ? UIColor(Color.gold) : .white
        contentView.layer.borderWidth = selected ? 2 : 0
        badge.text = file.subtitle + (saved ? "  ✓" : "")
        badge.isHidden = badge.text?.isEmpty != false
        accessibilityLabel = file.name
        accessibilityTraits = selected ? [.button, .selected] : [.button]
        accessibilityHint = selecting ? "点按选择，长按预览" : "查看大图"
        setNeedsLayout()
    }
}

struct AlbumGrid: UIViewRepresentable {
    let photos: [AlbumPhoto]
    let columns: Int
    let local: Bool
    let imported: Set<String>
    let selecting: Bool
    @Binding var selected: Set<String>
    let active: Bool
    let loading: Bool
    let canPage: Bool
    let camera: CameraStore
    let show: (AlbumPhoto, UIImage?) -> Void
    let more: () -> Void
    let reload: (() -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UICollectionView {
        let layout = UICollectionViewFlowLayout()
        layout.minimumLineSpacing = 3
        layout.minimumInteritemSpacing = 3
        let grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
        grid.backgroundColor = .clear
        grid.alwaysBounceVertical = true
        grid.keyboardDismissMode = .onDrag
        grid.contentInsetAdjustmentBehavior = .never
        grid.register(AlbumTile.self, forCellWithReuseIdentifier: "Photo")
        grid.accessibilityIdentifier = local ? "library-grid" : "camera-grid"
        let handler = context.coordinator
        handler.grid = grid
        grid.delegate = handler
        grid.dataSource = handler
        let pan = UIPanGestureRecognizer(target: handler, action: #selector(Coordinator.slide(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = handler
        grid.addGestureRecognizer(pan)
        // 仅在选择模式横向起手时接管。上下滑动继续由系统滚动、减速和下拉刷新处理。
        grid.panGestureRecognizer.require(toFail: pan)
        handler.pan = pan
        let hold = UILongPressGestureRecognizer(target: handler, action: #selector(Coordinator.hold(_:)))
        hold.minimumPressDuration = 0.42
        grid.addGestureRecognizer(hold)
        let refresh = UIRefreshControl()
        refresh.addTarget(handler, action: #selector(Coordinator.refresh), for: .valueChanged)
        if reload != nil { grid.refreshControl = refresh }
        return grid
    }

    func updateUIView(_ grid: UICollectionView, context: Context) {
        context.coordinator.update(self)
    }

    static func dismantleUIView(_ grid: UICollectionView, coordinator: Coordinator) { coordinator.stop() }

    @MainActor final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, UIGestureRecognizerDelegate {
        var parent: AlbumGrid
        weak var grid: UICollectionView?
        weak var pan: UIPanGestureRecognizer?
        private var gesture: CardRangeSelection<String>?
        private var link: CADisplayLink?
        private var pointer = CGPoint.zero
        private var ids: [String] = []
        private var work: Task<Void, Never>?
        private final class CachedTile {
            let image: UIImage
            let recipe: Recipe?
            init(_ image: UIImage, _ recipe: Recipe?) { self.image = image; self.recipe = recipe }
        }
        private let cache = NSCache<NSString, CachedTile>()
        private var requested = false
        private var lastRange: ClosedRange<Int>?

        init(_ parent: AlbumGrid) {
            self.parent = parent
            cache.countLimit = 50
            cache.totalCostLimit = 28 * 1024 * 1024
        }

        func stop() {
            finish()
            work?.cancel()
            grid = nil
        }

        func update(_ next: AlbumGrid) {
            guard let grid else { return }
            let old = parent
            parent = next
            if !next.selecting || !next.active { finish() }
            if !next.active { work?.cancel(); lastRange = nil }
            if !next.loading { grid.refreshControl?.endRefreshing() }
            let changed = old.photos.count != next.photos.count ||
                !zip(old.photos, next.photos).allSatisfy { $0.id == $1.id }
            if old.columns != next.columns {
                grid.collectionViewLayout.invalidateLayout()
                finish()
            }
            ids = next.photos.map(\.id)
            if changed {
                let append = next.photos.count > old.photos.count &&
                    zip(old.photos, next.photos).allSatisfy { $0.id == $1.id }
                if append && grid.numberOfItems(inSection: 0) == old.photos.count {
                    let paths = (old.photos.count..<next.photos.count).map { IndexPath(item: $0, section: 0) }
                    UIView.performWithoutAnimation { grid.insertItems(at: paths) }
                } else {
                    grid.reloadData()
                    if gesture != nil { finish() }
                    if next.photos.isEmpty { grid.setContentOffset(.zero, animated: false) }
                }
            }
            for case let cell as AlbumTile in grid.visibleCells {
                if let index = grid.indexPath(for: cell)?.item { configure(cell, index: index) }
            }
            if old.columns != next.columns || (changed && (next.local || next.photos.count <= old.photos.count)) ||
                old.active != next.active || old.loading != next.loading || old.canPage != next.canPage {
                lastRange = nil
            }
            DispatchQueue.main.async { [weak self] in self?.checkVisible() }
        }

        @objc func refresh() {
            guard !parent.loading else { grid?.refreshControl?.endRefreshing(); return }
            cache.removeAllObjects()
            lastRange = nil
            parent.reload?()
        }

        func collectionView(_ view: UICollectionView, numberOfItemsInSection section: Int) -> Int { parent.photos.count }

        func collectionView(_ view: UICollectionView, layout: UICollectionViewLayout, sizeForItemAt path: IndexPath) -> CGSize {
            let count = CGFloat(parent.columns)
            let width = max(1, floor((view.bounds.width - 3 * (count - 1)) / count))
            return CGSize(width: width, height: width)
        }

        func collectionView(_ view: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
            let cell = view.dequeueReusableCell(withReuseIdentifier: "Photo", for: path)
            if let tile = cell as? AlbumTile { configure(tile, index: path.item) }
            return cell
        }

        func collectionView(_ view: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
            DispatchQueue.main.async { [weak self] in self?.checkVisible() }
        }

        private func configure(_ cell: AlbumTile, index: Int) {
            guard parent.photos.indices.contains(index) else { return }
            let file = parent.photos[index]
            let key = file.id as NSString
            var cached = cache.object(forKey: key)
            // 编辑页退出和批量撤销的通知顺序不同，直接比对缓存对应的配方，避免旧图覆盖新效果。
            if let tile = cached, tile.recipe != file.shot?.recipe {
                cache.removeObject(forKey: key)
                cell.key = nil
                cached = nil
                work?.cancel()
                lastRange = nil
            }
            cell.configure(file, cached: cached?.image, selecting: parent.selecting,
                           selected: parent.selected.contains(file.id), saved: parent.imported.contains(file.id))
        }

        func collectionView(_ view: UICollectionView, didSelectItemAt path: IndexPath) {
            view.deselectItem(at: path, animated: false)
            guard gesture == nil, parent.photos.indices.contains(path.item) else { return }
            let file = parent.photos[path.item]
            if parent.selecting {
                var chosen = parent.selected
                if !chosen.insert(file.id).inserted { chosen.remove(file.id) }
                parent.selected = chosen
            } else { parent.show(file, (view.cellForItem(at: path) as? AlbumTile)?.picture.image) }
        }

        @objc func hold(_ recognizer: UILongPressGestureRecognizer) {
            guard recognizer.state == .began, let grid,
                  let path = grid.indexPathForItem(at: recognizer.location(in: grid)),
                  parent.photos.indices.contains(path.item) else { return }
            parent.show(parent.photos[path.item], (grid.cellForItem(at: path) as? AlbumTile)?.picture.image)
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard parent.selecting, parent.active, let grid, let pan, recognizer === pan else { return false }
            let v = pan.velocity(in: grid)
            return abs(v.x) > abs(v.y) && grid.indexPathForItem(at: pan.location(in: grid) - pan.translation(in: grid)) != nil
        }

        @objc func slide(_ recognizer: UIPanGestureRecognizer) {
            guard let grid else { return }
            let point = recognizer.location(in: grid)
            pointer = point - grid.contentOffset
            switch recognizer.state {
            case .began:
                guard let path = grid.indexPathForItem(at: point - recognizer.translation(in: grid)), ids.indices.contains(path.item) else { return }
                gesture = CardRangeSelection(start: ids[path.item], initial: parent.selected)
                work?.cancel()
                lastRange = nil
                let timer = CADisplayLink(target: self, selector: #selector(tick(_:)))
                timer.preferredFrameRateRange = .init(minimum: 30, maximum: 60, preferred: 60)
                timer.add(to: .main, forMode: .common)
                link = timer
                extendSelection()
            case .changed: extendSelection()
            case .ended: extendSelection(); finish(); checkVisible()
            case .cancelled, .failed: finish(); checkVisible()
            default: break
            }
        }

        private func finish() {
            link?.invalidate()
            link = nil
            gesture = nil
        }

        @objc private func tick(_ sender: CADisplayLink) {
            guard let grid, grid.window != nil, gesture != nil else { finish(); return }
            let velocity = CardRangeSelection<String>.velocity(y: pointer.y, height: grid.bounds.height)
            guard velocity != 0 else { return }
            let maxY = max(0, grid.contentSize.height - grid.bounds.height)
            let y = grid.contentOffset.y + velocity * (sender.targetTimestamp - sender.timestamp)
            grid.setContentOffset(CGPoint(x: 0, y: min(maxY, max(0, y))), animated: false)
            extendSelection()
            checkPage()
        }

        private func extendSelection() {
            guard let grid, let gesture, !ids.isEmpty else { return }
            let x = min(max(0, pointer.x), grid.bounds.width - 1)
            let y = min(max(0, pointer.y), grid.bounds.height - 1) + grid.contentOffset.y
            let columns = parent.columns
            let pitch = max(1, floor((grid.bounds.width + 3) / CGFloat(columns)))
            let end = min(ids.count - 1, max(0, Int(y / pitch)) * columns + min(columns - 1, Int(x / pitch)))
            if let result = gesture.selection(ids: ids, through: end), parent.selected != result {
                parent.selected = result
            }
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) { checkPage() }
        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { work?.cancel(); lastRange = nil }
        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { checkVisible() }
        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { checkVisible() }
        }

        private func nearBottom(_ grid: UICollectionView) -> Bool {
            grid.bounds.height > 0 && (parent.photos.isEmpty ||
                grid.contentSize.height - grid.bounds.maxY <= max(240, grid.bounds.width))
        }

        private func checkPage() {
            guard let grid, grid.window != nil, parent.active, parent.canPage, !parent.loading, !requested, nearBottom(grid) else { return }
            requested = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                requested = false
                guard let grid = self.grid, grid.window != nil, parent.active, parent.canPage, !parent.loading, nearBottom(grid) else { return }
                parent.more()
            }
        }

        private func checkVisible() {
            checkPage()
            guard let grid, grid.window != nil, !grid.isDragging, !grid.isDecelerating, gesture == nil,
                  parent.active, !parent.loading || parent.photos.count >= 9 else { return }
            let paths = grid.indexPathsForVisibleItems.sorted()
            guard let first = paths.first, let last = paths.last else { return }
            let range = first.item...last.item
            guard lastRange != range else { return }
            lastRange = range
            work?.cancel()
            work = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(self?.parent.local == true ? 10 : 130)) } catch { return }
                for path in paths {
                    guard !Task.isCancelled, let self, let grid = self.grid, parent.active,
                          parent.photos.indices.contains(path.item) else { return }
                    let file = parent.photos[path.item]
                    guard cache.object(forKey: file.id as NSString) == nil, grid.cellForItem(at: path) != nil else { continue }
                    let prepared: UIImage?
                    switch file {
                    case .remote(let entry):
                        prepared = (try? await parent.camera.sharpenGrid(entry)).flatMap { UIImage(data: $0) }
                    case .local(let shot):
                        prepared = try? await RenderEngine.shared.render(shot, shot.recipe, limit: parent.columns == 2 ? 640 : 480)
                    }
                    guard !Task.isCancelled, parent.photos.indices.contains(path.item), parent.photos[path.item].id == file.id,
                          parent.photos[path.item].shot?.recipe == file.shot?.recipe else { return }
                    guard let image = prepared else {
                        if let tile = grid.cellForItem(at: path) as? AlbumTile, tile.key == file.id, tile.picture.image == nil {
                            tile.picture.image = UIImage(systemName: "photo.badge.exclamationmark")
                            tile.picture.tintColor = UIColor(Color.subtle)
                            tile.picture.contentMode = .center
                        }
                        continue
                    }
                    cache.setObject(CachedTile(image, file.shot?.recipe), forKey: file.id as NSString, cost: Int(image.size.width * image.size.height) * 4)
                    if let tile = grid.cellForItem(at: path) as? AlbumTile, tile.key == file.id { tile.picture.contentMode = .scaleAspectFill; tile.picture.image = image }
                }
            }
        }
    }
}

private extension CGPoint {
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
}
