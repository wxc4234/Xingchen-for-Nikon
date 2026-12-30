import SwiftUI
import Vision
import CoreML
import VisionKit
import AVFoundation

// 识别结果只用于填写待确认的表单，扫描本身不能改变手机的网络。
struct CameraNetworkDraft: Equatable, Sendable {
    var ssid = ""
    var password = ""
    var complete: Bool { CameraNetwork(ssid: ssid, password: password).validation == nil }
    var empty: Bool { ssid.isEmpty && password.isEmpty }

    static func qr(_ value: String) -> Self? {
        guard value.hasPrefix("WIFI:"), value.utf8.count <= 1024 else { return nil }
        var fields = [String: String]()
        var token = ""
        var escaped = false
        for char in value.dropFirst(5) {
            if escaped {
                token.append(char)
                escaped = false
            } else if char == "\\" {
                escaped = true
            } else if char == ";" {
                if let separator = token.firstIndex(of: ":") {
                    let key = String(token[..<separator])
                    guard fields[key] == nil else { return nil }
                    fields[key] = String(token[token.index(after: separator)...])
                }
                token = ""
            } else {
                token.append(char)
            }
        }
        guard !escaped, token.isEmpty, let type = fields["T"], ["WPA","WPA2","WPA3","SAE"].contains(type.uppercased()),
              let ssid = fields["S"], let password = fields["P"] else { return nil }
        let result = Self(ssid: ssid, password: password)
        return result.complete ? result : nil
    }

    static func read(_ input: [String]) -> Self {
        // 机身屏幕的两列有时会被 Vision 合并。先按密码标签拆开，避免把密码带进可见的 SSID。
        let lines = input.prefix(80).flatMap { value in
            String(value.prefix(512))
                .replacingOccurrences(of: #"(?i)[ \t]+(?=(?:Wi[-‑ ]?Fi\s*)?(?:Password|Passphrase|Key|密\s*码|密钥|加密密钥|加密密码)(?:\s*[:：]|\s+))"#,
                                      with: "\n", options: .regularExpression)
                .components(separatedBy: .newlines)
        }.prefix(80)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let networkLabel = #"(?i)^(?:SSID|网\s*络\s*名(?:\s*称)?(?:\s*[（(]SSID[)）])?|Wi[-‑ ]?Fi\s*名称|Network\s+Name)(?:\s*[:：]\s*|\s+|$)"#
        let passwordLabel = #"(?i)^(?:Wi[-‑ ]?Fi\s*)?(?:Password|Passphrase|Key|密\s*码|密钥|加密密钥|加密密码)(?:\s*[:：]\s*|\s+|$)"#
        func labeled(_ pattern: String) -> String {
            for (i, line) in lines.enumerated() {
                guard let range = line.range(of: pattern, options: .regularExpression) else { continue }
                let inline = String(line[range.upperBound...])
                if !inline.isEmpty { return inline }
                if i + 1 < lines.count {
                    let next = lines[i + 1]
                    if next.range(of: passwordLabel, options: .regularExpression) == nil,
                       next.range(of: networkLabel, options: .regularExpression) == nil { return next }
                }
            }
            return ""
        }
        let nikon = lines.first { $0.range(of: #"(?i)^(?:NIKON[_ -]?)?Z[_ ]?\d{1,3}[A-Z0-9]*[_-][A-Z0-9_-]{3,}$"#, options: .regularExpression) != nil }
        var result = Self(ssid: labeled(networkLabel), password: labeled(passwordLabel))
        if result.ssid.isEmpty, let nikon { result.ssid = nikon }
        if result.password.isEmpty, let nikon, let index = lines.firstIndex(of: nikon), index + 1 < lines.count {
            // 无标签时只采纳紧跟在尼康默认网络名下的一行，不从整张图猜密码。
            let next = lines[index + 1]
            if next.range(of: #"^[!-~]{8,63}$"#, options: .regularExpression) != nil,
               !next.contains(":"), next.lowercased() != "password" { result.password = next }
        }
        return result
    }

    static func image(_ data: Data) async throws -> Self {
        try await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2048
                  ] as CFDictionary) else { throw CameraWiFiIssue.invalid }
            func perform(_ request: VNRequest) throws {
                #if targetEnvironment(simulator)
                // 模拟器没有实际设备的神经网络引擎。
                if let cpu = MLComputeDevice.allComputeDevices.first(where: { if case .cpu = $0 { true } else { false } }) {
                    request.setComputeDevice(cpu, for: .main)
                }
                #endif
                try VNImageRequestHandler(cgImage: image).perform([request])
            }
            // 两项识别独立运行，某个识别模型不可用时，另一种输入仍能使用。
            let codes = VNDetectBarcodesRequest()
            codes.symbologies = [.qr]
            try? perform(codes)
            for code in codes.results ?? [] {
                if let string = code.payloadStringValue, let result = qr(string) { return result }
            }
            if let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) {
                for case let code as CIQRCodeFeature in detector.features(in: CIImage(cgImage: image)) {
                    if let string = code.messageString, let result = qr(string) { return result }
                }
            }
            var candidate = Self()
            for level in [VNRequestTextRecognitionLevel.accurate, .fast] {
                let text = VNRecognizeTextRequest()
                text.recognitionLevel = level
                text.recognitionLanguages = level == .accurate ? ["en-US", "zh-Hans"] : ["en-US"]
                text.usesLanguageCorrection = false
                do { try perform(text) }
                catch {
                    if level == .fast && candidate.empty { throw error }
                    continue
                }
                let result = read(text.results?.compactMap { $0.topCandidates(1).first?.string } ?? [])
                if result.complete { return result }
                if candidate.empty { candidate = result }
            }
            return candidate
        }.value
    }
}

#if HOTSPOT
private struct ScannerSurface: UIViewControllerRepresentable {
    let scanner: DataScannerViewController
    func makeUIViewController(context: Context) -> DataScannerViewController { scanner }
    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}
}

struct CameraNetworkScanner: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var scanner: DataScannerViewController?
    @State private var result = CameraNetworkDraft()
    @State private var problem: String?
    @State private var busy = false
    @State private var denied = false
    let accept: (CameraNetworkDraft) -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Text("对准机身的 Wi-Fi 页面").font(.title3.bold())
                Text("拍清网络名（SSID）和密码两行文字，可双指放大。").smallCaption()
                if let scanner {
                    ScannerSurface(scanner: scanner)
                        .clipShape(.rect(cornerRadius: 24))
                        .overlay { RoundedRectangle(cornerRadius: 24).stroke(Color.gold.opacity(0.75), lineWidth: 2) }
                        .task(id: phase) { if phase == .active { await listen(scanner) } }
                } else if problem == nil { Spacer(); ProgressView(); Spacer() }
                if let problem {
                    Text(problem).font(.subheadline).foregroundStyle(Color.orange)
                    if denied {
                        Button("打开相机权限设置") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                    }
                }
                if let scanner {
                    Button {
                        if result.complete { finish(result) }
                        else { Task { await readPhoto(scanner) } }
                    } label: {
                        Label(busy ? "正在识别" : result.complete ? "使用识别结果" : "拍下识别",
                              systemImage: result.complete ? "checkmark.circle" : "camera")
                    }.buttonStyle(GoldButton()).disabled(busy)
                }
                Text("仅在本机识别，不保存照片。确认后才会加入网络。").smallCaption()
                Button("返回手动填写") { dismiss() }
            }
            .padding(20).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.ink)
            .navigationTitle("扫描相机屏幕").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("取消") { dismiss() } }
            .task(id: phase) {
                guard phase == .active, scanner == nil else { return }
                guard DataScannerViewController.isSupported else {
                    problem = "当前设备不能实时扫描，请返回并选择机身照片。"
                    return
                }
                guard await AVCaptureDevice.requestAccess(for: .video) else {
                    denied = true
                    problem = "需要相机权限才能扫描，也可以返回并选择机身照片。"
                    return
                }
                guard !Task.isCancelled else { return }
                denied = false
                problem = nil
                scanner = DataScannerViewController(recognizedDataTypes: [
                    .text(languages: ["en-US", "zh-Hans"]), .barcode(symbologies: [.qr])
                ], qualityLevel: .accurate, recognizesMultipleItems: true, isHighFrameRateTrackingEnabled: false,
                   isGuidanceEnabled: false, isHighlightingEnabled: true)
            }
        }
    }

    @MainActor private func listen(_ scanner: DataScannerViewController) async {
        result = .init()
        do { try scanner.startScanning() }
        catch { problem = "相机暂不可用，请返回并选择机身照片。"; return }
        defer { scanner.stopScanning() }
        for await items in scanner.recognizedItems {
            if Task.isCancelled { return }
            var lines: [(CGFloat, String)] = []
            for item in items {
                switch item {
                case .barcode(let code):
                    if let payload = code.payloadStringValue, let found = CameraNetworkDraft.qr(payload), !busy {
                        finish(found)
                        return
                    }
                case .text(let text): lines.append((text.bounds.topLeft.y, text.transcript))
                @unknown default: break
                }
            }
            let read = CameraNetworkDraft.read(lines.sorted { $0.0 < $1.0 }.map(\.1))
            result = read
            if read.complete { problem = nil }
        }
    }

    @MainActor private func readPhoto(_ scanner: DataScannerViewController) async {
        busy = true
        defer { busy = false }
        do {
            guard let data = try await scanner.capturePhoto().jpegData(compressionQuality: 0.94) else { throw CameraWiFiIssue.invalid }
            let read = try await CameraNetworkDraft.image(data)
            if !read.empty { finish(read); return }
        } catch {}
        problem = "没有读到网络名和密码。请避开反光、放大文字后再试。"
    }

    private func finish(_ draft: CameraNetworkDraft) {
        scanner?.stopScanning()
        accept(draft)
        dismiss()
    }
}
#endif
