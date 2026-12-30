import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

@main
@MainActor
struct FramePortApp: App {
    @StateObject private var library: Library
    @StateObject private var camera: CameraStore
    @StateObject private var bluetooth = BluetoothLink()
    @StateObject private var routes = Routes()

    init() {
        let library = Library()
        _library = StateObject(wrappedValue: library)
        _camera = StateObject(wrappedValue: CameraStore(library: library, queueURL: Paths.root.appending(path: "queue.json"), wifi: SystemCameraWiFi()))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(library)
                .environmentObject(camera)
                .environmentObject(bluetooth)
                .environmentObject(routes)
                .environment(\.locale, Locale(identifier: "zh_CN"))
                .preferredColorScheme(.dark)
                .tint(.gold)
        }
    }
}

enum Screen: String, CaseIterable {
    case home = "设备", card = "相机相册", remote = "遥控", library = "图库"
    var icon: String {
        switch self {
        case .home: "camera"
        case .card: "sdcard"
        case .remote: "viewfinder"
        case .library: "photo.stack"
        }
    }
}

enum Panel: String, Identifiable {
    case connect, help, auto, bluetooth, videos, usb, storage
    var id: String { rawValue }
}

@MainActor
final class Routes: ObservableObject {
    @Published var tab = Screen.home
    @Published var panel: Panel?
    @Published var showSources = false
    @Published var picker = false
    @Published var files = false

    func connect() { panel = .connect }

    func quickConnect(_ camera: CameraStore) {
        camera.quickConnect()
        panel = .connect
    }
}

struct RootView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var camera: CameraStore
    @EnvironmentObject private var bluetooth: BluetoothLink
    @EnvironmentObject private var routes: Routes
    @Environment(\.scenePhase) private var phase
    @State private var picked = [PhotosPickerItem]()
    @State private var sourceOptions = false

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch routes.tab {
                case .home: HomeView()
                case .card: CardBrowser()
                case .remote: RemoteView()
                case .library: LibraryView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                ToastView()
                    .padding(.bottom, routes.tab == .remote ? 92 : routes.tab == .library ? 52 : routes.tab == .card ? 62 : 0)
                    .allowsHitTesting(false)
            }
            tabBar
        }
        .background(Color.ink.ignoresSafeArea())
        .onOpenURL { url in
            guard url.isFileURL else { return }
            guard library.progress == nil, library.editor == nil else {
                library.toast("请先完成当前编辑或导入")
                return
            }
            routes.panel = nil
            camera.queueVisible = false
            routes.tab = .library
            library.load(files: [url])
        }
        // 让 SwiftUI 自行收起菜单，不在菜单更新期间向整个页面树发布跳转状态。
        .onChange(of: routes.showSources) { _, present in
            guard present else { return }
            routes.showSources = false
            sourceOptions = true
        }
        .confirmationDialog("从哪里导入？", isPresented: $sourceOptions, titleVisibility: .visible) {
            Button("从系统照片选择") { routes.picker = true }
            Button("从文件或读卡器导入") { routes.files = true }
            Button("USB 直连相机") { routes.tab = .library; routes.panel = .usb }
            Button("从相机选择") { routes.tab = .card; if !camera.online { routes.quickConnect(camera) } }
            Button("体验 \(Demo.allCases.count) 张内置样片") {
                Task { @MainActor in
                    routes.tab = .library
                    library.load(samples: Demo.allCases)
                }
            }
            Button("取消", role: .cancel) {}
        }
        .photosPicker(isPresented: $routes.picker, selection: $picked, maxSelectionCount: 100,
                      selectionBehavior: .ordered, matching: .any(of:[.images,.videos]), preferredItemEncoding: .current)
        .onChange(of: picked) { _, files in
            guard !files.isEmpty else { return }
            routes.tab = .library
            library.load(items: files)
            picked = []
        }
        .fileImporter(isPresented: $routes.files, allowedContentTypes: [.image, .rawImage, .movie], allowsMultipleSelection: true) { result in
            do {
                let files = try result.get()
                routes.tab = .library
                library.load(files: files)
            } catch { library.alert = error.localizedDescription }
        }
        .sheet(item: $routes.panel) { panel in
            Group {
                switch panel {
                case .connect, .bluetooth: ConnectView(useBluetooth: panel == .bluetooth)
                case .help: GuideView()
                case .auto: AutoView()
                case .videos: MovieLibrary()
                case .usb: USBImportView()
                case .storage: StorageView()
                }
            }.presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $camera.queueVisible) { QueueView() }
        .fullScreenCover(item: $library.editor) { shot in
            #if DEBUG && targetEnvironment(simulator)
            // 模拟系统展示全屏页面时遗漏上下安全区的情形，仅供布局回归使用。
            if ProcessInfo.processInfo.environment["FRAMEPORT_TEST_EDGE_TO_EDGE"] == "1" {
                EditorView(shot: shot).ignoresSafeArea(.container, edges: .vertical)
            } else {
                EditorView(shot: shot)
            }
            #else
            EditorView(shot: shot)
            #endif
        }
        .alert("\(Brand.name)", isPresented: .showing($library.alert)) { Button("好") {} } message: { Text(library.alert ?? "") }
        .overlay {
            if let progress = library.progress {
                ZStack {
                    Color.black.opacity(0.6).ignoresSafeArea()
                    VStack(spacing: 20) {
                        ProgressView()
                        Text(progress).monospacedDigit()
                        Button("停止导入") { library.stopImport() }
                    }.padding(32).panel()
                }
            }
        }
        .task {
            if library.editor == nil && library.progress == nil { camera.connectAtLaunch() }
        }
        .onChange(of: phase) { _, state in
            guard state != .inactive else { return }
            camera.applicationActive(state == .active)
            bluetooth.setForeground(state == .active)
        }
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(Screen.allCases, id: \.self) { screen in
                let active = routes.tab == screen
                Button {
                    routes.tab = screen
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: screen.icon)
                            .symbolVariant(active && screen != .remote ? .fill : .none)
                            .font(.system(size: 21, weight: .medium)).frame(height: 24)
                        Text(screen.rawValue).font(.system(size: 11, weight: .medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .foregroundStyle(active ? Color.gold : Color.subtle)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("tab-\(screen.rawValue)")
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(.top, 7).padding(.horizontal, 6)
        .background(Color.bar.ignoresSafeArea())
        .overlay(alignment: .top) { Divider() }
    }
}
