import SwiftUI

enum Brand {
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "星辰"
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.1.1"
}

extension Color {
    static let ink = Color(red: 0.046, green: 0.050, blue: 0.057)
    static let bar = Color(red: 0.071, green: 0.076, blue: 0.084)
    static let panel = Color(red: 0.108, green: 0.115, blue: 0.128)
    static let tile = Color.white.opacity(0.085)
    static let subtle = Color(white: 0.65)
    static let gold = Color(red: 1.0, green: 0.806, blue: 0.174)
}

extension Binding where Value == Bool {
    static func showing<T>(_ optional: Binding<T?>) -> Self {
        Binding<Bool>(get: { optional.wrappedValue != nil }, set: { if !$0 { optional.wrappedValue = nil } })
    }
}

extension View {
    func panel(radius: CGFloat = 20) -> some View {
        background(Color.panel, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
    func smallCaption() -> some View { font(.footnote).foregroundStyle(Color.subtle).lineSpacing(4) }
}

struct GoldButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: compact ? 15 : 16, weight: .semibold))
            .foregroundStyle(Color.black).padding(.horizontal, compact ? 17 : 20)
            .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 42 : 52)
            .background(Color.gold, in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
    }
}

struct RoundButton: View {
    let symbol: String
    let label: String
    var accent = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium))
                .foregroundStyle(accent ? Color.gold : .white)
                .frame(width: 39, height: 39).background(Color.tile, in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel(label)
    }
}

struct SectionTitle<Trailing: View>: View {
    let title: String
    @ViewBuilder let trailing: () -> Trailing
    var body: some View {
        HStack {
            Text(title).font(.system(size: 20, weight: .semibold))
            Spacer()
            trailing().font(.system(size: 14, weight: .medium))
        }
    }
}

struct Tag: View {
    let text: String
    var active = false
    var inset: CGFloat = 15
    var body: some View {
        Text(text).font(.system(size: 13, weight: .medium)).lineLimit(1)
            .padding(.horizontal, inset).frame(height: 35)
            .foregroundStyle(active ? .black : .white)
            .background(active ? Color.gold : Color.tile, in: Capsule())
    }
}

struct EmptyPanel: View {
    let symbol: String
    let title: String
    let message: String
    let actionTitle: String
    let action: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 40, weight: .light)).foregroundStyle(Color.gold)
                .frame(width: 88, height: 88).background(Color.gold.opacity(0.08), in: Circle())
            Text(title).font(.title3.bold()).padding(.top, 8)
            Text(message).smallCaption().multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button(actionTitle, action: action).buttonStyle(GoldButton(compact: true)).padding(.top, 10)
        }.frame(maxWidth: .infinity).padding(32)
    }
}

struct ToastView: View {
    @EnvironmentObject private var library: Library
    var body: some View {
        if let message = library.notice {
            Text(message).font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
                .padding(.horizontal, 18).padding(.vertical, 12)
                .background(.ultraThickMaterial, in: Capsule())
                .padding().allowsHitTesting(false)
        }
    }
}

struct TransferButton: View {
    @EnvironmentObject private var camera: CameraStore
    var body: some View {
        RoundButton(symbol: "arrow.down.to.line", label: "传输队列") { camera.queueVisible = true }
            .overlay(alignment: .topTrailing) {
                if camera.pending > 0 {
                    Text("\(camera.pending)").font(.caption2.bold()).foregroundStyle(.black)
                        .padding(4).background(Color.gold, in: Circle()).allowsHitTesting(false)
                }
            }
    }
}

struct PhotoTile: View {
    let shot: Shot
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        GeometryReader { bounds in
            ZStack {
                Color.panel
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                else if failed { Image(systemName: "photo.badge.exclamationmark").foregroundStyle(Color.subtle) }
                else { ProgressView().controlSize(.small) }
            }.frame(width: bounds.size.width, height: bounds.size.height).clipped()
        }
        .task(id: shot) {
            failed = false
            do {
                let next = try await RenderEngine.shared.render(shot, shot.recipe, limit: 356)
                if !Task.isCancelled { image = next }
            } catch {
                if !Task.isCancelled { image = nil; failed = true }
            }
        }
    }
}

enum Bundled {
    static let camera = Bundle.main.url(forResource: "Camera", withExtension: "png").flatMap { UIImage(contentsOfFile: $0.path) } ?? UIImage()
    static let samples = Dictionary(uniqueKeysWithValues: Demo.allCases.map { sample in
        (sample, sample.url.flatMap { UIImage(contentsOfFile: $0.path) } ?? UIImage())
    })
}

struct SampleTile: View {
    let sample: Demo
    var body: some View {
        GeometryReader { proxy in
            Image(uiImage: Bundled.samples[sample] ?? UIImage()).resizable().scaledToFill()
                .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                .overlay(LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom))
                .overlay(alignment: .bottomLeading) {
                    Text(sample.rawValue).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).padding(11)
                }
        }
    }
}
