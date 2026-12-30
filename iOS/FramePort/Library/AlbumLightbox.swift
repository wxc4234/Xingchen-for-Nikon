import SwiftUI
import UIKit

struct AlbumLightbox: View {
    @EnvironmentObject private var camera: CameraStore
    @Environment(\.dismiss) private var dismiss
    let items: [AlbumPhoto]
    @Binding var selected: Set<String>
    let more: () -> Void
    let save: (AlbumPhoto) -> Void
    @State private var current: AlbumPhoto
    @State private var opening: UIImage?
    @State private var share: Shot?
    @State private var detail: CardDetail?
    @State private var loading = true
    @State private var fine = false
    @State private var attempt = 0
    @State private var feedback: String?
    @State private var zoomed = false

    init(file: AlbumPhoto, image: UIImage?, items: [AlbumPhoto], selected: Binding<Set<String>>,
         more: @escaping () -> Void, save: @escaping (AlbumPhoto) -> Void) {
        self.items = items
        _current = State(initialValue: file)
        _opening = State(initialValue: image)
        _selected = selected
        self.more = more
        self.save = save
    }

    private var index: Int { items.firstIndex { $0.id == current.id } ?? 0 }
    private var picked: Bool { selected.contains(current.id) }
    private var displayed: UIImage? { detail?.image ?? opening ?? current.file?.thumb.flatMap { UIImage(data: $0) } }
    private var request: String { "\(current.id):\(fine):\(attempt)" }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                RoundButton(symbol: "xmark", label: current.shot == nil ? "返回相机相册" : "返回图库") { dismiss() }
                Spacer()
                VStack(spacing: 3) {
                    Text(current.name).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.75)
                    Text("\(index + 1) / \(items.count)\(current.file != nil && camera.more ? "+" : "")")
                        .font(.caption.monospacedDigit()).foregroundStyle(Color.subtle)
                }
                Spacer()
                RoundButton(symbol: picked ? "checkmark.circle.fill" : "circle", label: picked ? "取消选中" : "选中这张", accent: picked) {
                    if picked { selected.remove(current.id) } else { selected.insert(current.id) }
                }
            }.padding(.horizontal, 12).padding(.vertical, 6)
            CardZoom(image: displayed, key: current.id, page: move) { isZoomed in
                zoomed = isZoomed
                if isZoomed && detail?.finer == true && !loading { fine = true }
            }
            .overlay(alignment: .top) {
                if loading {
                    HStack(spacing: 7) {
                        ProgressView().controlSize(.small)
                        Text(fine ? "正在读取细节" : "正在读取高清预览")
                    }.font(.footnote).padding(10).background(.black.opacity(0.74), in: Capsule())
                        .allowsHitTesting(false).padding(.top, 8)
                }
            }
            HStack {
                RoundButton(symbol: "chevron.left", label: "上一张") { move(-1) }.disabled(index == 0).opacity(index == 0 ? 0.3 : 1)
                Spacer()
                VStack(spacing: 4) {
                    Text(detail?.label ?? (displayed == nil ? "等待预览" : "缩略图"))
                        .font(.subheadline.weight(.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                        .accessibilityIdentifier("camera-detail-quality")
                    let size = ByteCountFormatter.string(fromByteCount: current.bytes, countStyle: .file)
                    Text([current.date?.formatted(.dateTime.month().day().hour().minute()), size, current.ext].compactMap { $0 }.joined(separator: "  ·  "))
                        .font(.caption).foregroundStyle(Color.subtle).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer()
                RoundButton(symbol: "chevron.right", label: "下一张") { move(1) }
                    .disabled(index + 1 >= items.count).opacity(index + 1 >= items.count ? 0.3 : 1)
            }.padding(.horizontal, 12).padding(.vertical, 7)
            if let shot = current.shot, !shot.settings.isEmpty {
                Text(shot.settings).font(.footnote.monospacedDigit()).foregroundStyle(Color.subtle).lineLimit(1).minimumScaleFactor(0.8)
            }
            if let feedback {
                HStack {
                    Text(feedback).font(.caption).foregroundStyle(Color.subtle).lineLimit(3)
                    Button(fine || current.shot != nil ? "重试" : "读取原片") { fine = true; attempt += 1 }.font(.footnote).fixedSize()
                }.padding(.horizontal)
            } else {
                Text(zoomed ? "双击还原，再左右滑动切换照片" : "左右滑动切换 · 双击或捏合放大")
                    .font(.caption).foregroundStyle(Color.subtle).padding(.vertical, 3)
            }
            HStack(spacing: 10) {
                if detail?.finer == true {
                    Button("精看") { fine = true }.font(.subheadline.bold()).frame(width: 80, height: 52)
                        .background(Color.tile, in: Capsule()).disabled(loading)
                }
                if let shot = current.shot {
                    RoundButton(symbol: "square.and.arrow.up", label: "导出这张照片") { share = shot }
                }
                Button(current.shot == nil ? "传入这张原片" : "编辑照片") { save(current); dismiss() }.buttonStyle(GoldButton())
            }.padding(.horizontal, 16).padding(.vertical, 12)
        }
        .background(Color.black.ignoresSafeArea())
        .sheet(item: $share) { shot in ExportView(shots: [shot]) }
        .task(id: request) {
            loading = true
            feedback = nil
            let file = current, full = fine
            do {
                // 连续翻页时，短暂停留后再启动无线请求。旧页任务的回包不能覆盖新页。
                try await Task.sleep(for: .milliseconds(90))
                let fetched: CardDetail
                switch file {
                case .remote(let item):
                    fetched = try await camera.inspect(item, fine: full)
                case .local(let shot):
                    let image = try await RenderEngine.shared.render(shot, shot.recipe, limit: full ? 5568 : 2400)
                    let kind: CardPicture.Kind = shot.recipe == Recipe() ? .local : .edited
                    fetched = CardDetail(image: image, kind: kind, finer: !full && max(shot.width, shot.height) > 2400)
                }
                try Task.checkCancellation()
                guard file.id == current.id else { return }
                detail = fetched
                if zoomed && fetched.finer && !full { fine = true }
            } catch {
                guard !Task.isCancelled, current.id == file.id else { return }
                feedback = error.localizedDescription
            }
            loading = false
        }
        .onChange(of: camera.online) { _, connected in if !connected && current.file != nil { dismiss() } }
        .onChange(of: camera.loading, initial: true) { _, loading in
            if current.file != nil && !loading && index + 6 >= items.count { more() }
        }
    }

    private func move(_ offset: Int) {
        let position = index + offset
        guard items.indices.contains(position) else { return }
        detail = nil
        opening = nil
        feedback = nil
        fine = false
        zoomed = false
        loading = true
        current = items[position]
        if current.file != nil && position + 6 >= items.count { more() }
    }
}

// 预览使用完整画幅。细节图到达时保留缩放位置，换片才回到适合屏幕的比例。
private struct CardZoom: UIViewRepresentable {
    let image: UIImage?
    let key: String
    let page: (Int) -> Void
    let zoomChanged: (Bool) -> Void

    func makeUIView(context: Context) -> Canvas { Canvas() }

    func updateUIView(_ view: Canvas, context: Context) {
        view.page = page
        view.changed = zoomChanged
        view.show(image, key: key)
    }

    final class Canvas: UIScrollView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        let picture = UIImageView()
        var page: ((Int) -> Void)?
        var changed: ((Bool) -> Void)?
        private var current: String?
        private var previous = CGSize.zero
        private var zoomed = false

        init() {
            super.init(frame: .zero)
            accessibilityIdentifier = "card-zoom"
            contentInsetAdjustmentBehavior = .never
            backgroundColor = .black
            delegate = self
            minimumZoomScale = 1
            maximumZoomScale = 10
            showsHorizontalScrollIndicator = false
            showsVerticalScrollIndicator = false
            picture.contentMode = .scaleAspectFit
            addSubview(picture)
            let tap = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
            tap.numberOfTapsRequired = 2
            addGestureRecognizer(tap)
            for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
                let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swipe(_:)))
                swipe.direction = direction
                swipe.delegate = self
                addGestureRecognizer(swipe)
                panGestureRecognizer.require(toFail: swipe)
            }
        }

        required init?(coder: NSCoder) { nil }

        func show(_ image: UIImage?, key: String) {
            if key != current {
                current = key
                previous = .zero
                setZoomScale(1, animated: false)
                contentOffset = .zero
            }
            if picture.image == nil && image != nil { previous = .zero }
            if let a = picture.image?.size, let b = image?.size, zoomScale <= 1.01,
               abs(a.width / a.height - b.width / b.height) > 0.04 { previous = .zero }
            picture.image = image
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.width > 0, bounds.height > 0, let image = picture.image else { return }
            if previous != bounds.size {
                previous = bounds.size
                setZoomScale(1, animated: false)
                let ratio = min(bounds.width / image.size.width, bounds.height / image.size.height)
                picture.frame = CGRect(x: 0, y: 0, width: image.size.width * ratio, height: image.size.height * ratio)
                contentSize = picture.frame.size
            }
            centerPicture()
        }

        private func centerPicture() {
            let x = max(0, (bounds.width - picture.frame.width) / 2)
            let y = max(0, (bounds.height - picture.frame.height) / 2)
            let insets = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
            if contentInset != insets { contentInset = insets }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            centerPicture()
            let active = zoomScale > 1.01
            if active != zoomed {
                zoomed = active
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.zoomed == active else { return }
                    self.changed?(active)
                }
            }
        }

        override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            if gesture is UISwipeGestureRecognizer { return zoomScale <= 1.01 }
            return super.gestureRecognizerShouldBegin(gesture)
        }

        @objc private func swipe(_ gesture: UISwipeGestureRecognizer) {
            if zoomScale <= 1.01 { page?(gesture.direction == .left ? 1 : -1) }
        }

        @objc private func doubleTap(_ gesture: UITapGestureRecognizer) {
            if zoomScale > 1.01 { setZoomScale(1, animated: true); return }
            let point = gesture.location(in: picture)
            let size = CGSize(width: bounds.width / 3, height: bounds.height / 3)
            zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }
    }
}
