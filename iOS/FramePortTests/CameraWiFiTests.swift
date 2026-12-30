import XCTest
import CoreImage.CIFilterBuiltins
@testable import FramePort

private struct UnreachableCameraWire: PTPWire {
    func send(_ data: Data) async throws { throw CameraFault.timeout }
    func read(_ count: Int, waitingForEvent: Bool) async throws -> Data { throw CameraFault.timeout }
    func stop() {}
}

@MainActor
final class CameraWiFiDouble: CameraWiFiLink {
    var pathChanged: (() -> Void)?
    var route = CameraWiFiState.ready
    var fault: CameraWiFiIssue?
    var associated = false
    var approved = false
    var readyOnJoin = false
    var subnet: Bool?
    func onLocalSubnet(_ address: String) -> Bool? { subnet }
    var joins = [Bool]()
    var removed = [String]()
    var checks = 0
    var states: [CameraWiFiState] = []
    func state(for network: CameraNetwork?) async -> CameraWiFiState {
        checks += 1
        if network == nil && route != .offline { return .ready }
        if !states.isEmpty { return states.removeFirst() }
        return route
    }
    func join(_ network: CameraNetwork, remember: Bool) async throws -> Bool {
        joins.append(remember)
        if let fault { throw fault }
        if readyOnJoin { route = .ready }
        return associated
    }
    func configured(_ ssid: String) async -> Bool { approved }
    func forget(_ ssid: String) { removed.append(ssid) }
}

final class CameraWiFiTests: XCTestCase {
    private let sample = CameraNetwork(ssid: "Z50II_TEST", password: "Sample-Only")

    func testReadScreenInChineseEnglishAndSplitLines() {
        let expected = CameraNetworkDraft(ssid: sample.ssid, password: sample.password)
        for lines in [["SSID：Z50II_TEST", "密码：Sample-Only"],
                      ["网 络 名 称（SSID）：Z50II_TEST 密 码：Sample-Only"],
                      ["SSID: Z50II_TEST     Password: Sample-Only"],
                      ["SSID", "Z50II_TEST", "Password", "Sample-Only"],
                      ["网络名 Z50II_TEST\n加密密钥: Sample-Only"], ["Z50II_TEST", "Sample-Only"]] {
            XCTAssertEqual(CameraNetworkDraft.read(lines), expected)
        }
        XCTAssertTrue(CameraNetworkDraft.read(["Password", "SSID:", "some_name"]).password.isEmpty)
        XCTAssertTrue(CameraNetworkDraft.read(["a picture elsewhere","not-a-password"]).empty)
        XCTAssertFalse(CameraNetworkDraft.read(["SSID: Z50II_TEST", "密码: 12345"]).complete)
    }

    func testWiFiQRPreservesEscapesAndRejectsUnrelatedCodes() throws {
        let result = try XCTUnwrap(CameraNetworkDraft.qr(#"WIFI:T:WPA;S:Z50II\;EX;P:x\,y\:z\;1\\2;;"#))
        XCTAssertEqual(result.ssid, "Z50II;EX")
        XCTAssertEqual(result.password, #"x,y:z;1\2"#)
        XCTAssertNil(CameraNetworkDraft.qr("https://example.com"))
        XCTAssertNil(CameraNetworkDraft.qr("WIFI:T:nopass;S:OPEN;;"))
        XCTAssertNil(CameraNetworkDraft.qr("WIFI:T:WPA;S:A;S:B;P:Sample-Only;;"))
        XCTAssertNil(CameraNetworkDraft.qr("WIFI:T:WPA;S:A;P:short;;"))
        XCTAssertNotNil(CameraNetwork(ssid: "", password: sample.password).validation)
        XCTAssertNotNil(CameraNetwork(ssid: sample.ssid, password: sample.password, address: "8.8.8.8").validation)
        XCTAssertNotNil(CameraNetwork(ssid: sample.ssid, password: "xxyy\nzzuu").validation)
    }

    func testRecognizeLocalWiFiQRImage() async throws {
        let generator = CIFilter.qrCodeGenerator()
        generator.message = Data("WIFI:T:WPA;S:Z50II_TEST;P:Sample-Only;;".utf8)
        let image = try XCTUnwrap(generator.outputImage).transformed(by: .init(scaleX: 10, y: 10))
        let padded = image.extent.insetBy(dx: -60, dy: -60)
        let qr = image.composited(over: CIImage(color: .white).cropped(to: padded))
        let cg = try XCTUnwrap(CIContext(options: [.useSoftwareRenderer: true]).createCGImage(qr, from: padded))
        let data = try XCTUnwrap(UIImage(cgImage: cg).pngData())
        let result = try await CameraNetworkDraft.image(data)
        XCTAssertEqual(result, CameraNetworkDraft(ssid: sample.ssid, password: sample.password))
    }

    func testRecognizeCameraScreenTextImage() async throws {
        let data = await MainActor.run {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let size = CGSize(width: 1200, height: 620)
            return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
                UIColor.black.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedSystemFont(ofSize: 58, weight: .medium), .foregroundColor: UIColor.white]
                ("SSID: Z50II_TEST" as NSString).draw(at: CGPoint(x: 72, y: 100), withAttributes: attributes)
                ("Password: Sample-Only" as NSString).draw(at: CGPoint(x: 72, y: 290), withAttributes: attributes)
            }
        }
        let result = try await CameraNetworkDraft.image(data)
        XCTAssertEqual(result, CameraNetworkDraft(ssid: sample.ssid, password: sample.password))
    }

    func testCredentialsRoundTripAndClear() {
        let vault = CameraNetworkVault(account: UUID().uuidString)
        defer { _ = vault.clear() }
        XCTAssertNil(vault.load())
        XCTAssertTrue(vault.save(sample))
        XCTAssertEqual(vault.load(), sample)
        let changed = CameraNetwork(ssid: "Z50II_OTHER", password: sample.password)
        XCTAssertTrue(vault.save(changed))
        XCTAssertEqual(vault.load(), changed)
        XCTAssertFalse(vault.save(CameraNetwork(ssid: "", password: sample.password)))
        XCTAssertEqual(vault.load(), changed)
        XCTAssertTrue(vault.clear())
        XCTAssertTrue(vault.clear())
        XCTAssertNil(vault.load())
    }

    @MainActor func testHotspotNotReadyWhenApplyCompletes() async throws {
        let wifi = CameraWiFiDouble()
        wifi.states = [.other, .offline, .unknown, .other, .ready]
        let gate = CameraNetworkGate(wifi, poll: .milliseconds(1))
        var waited = 0
        try await gate.wait(for: sample, remember: true, until: .now.advanced(by: .seconds(2))) { _, waiting in
            if waiting { waited += 1 }
        }
        XCTAssertTrue(gate.verified)
        XCTAssertEqual(waited, 3)
        XCTAssertEqual(wifi.joins, [true])
        XCTAssertEqual(wifi.checks, 5)
        try await gate.wait(for: sample, remember: true, until: .now.advanced(by: .seconds(2))) { _,_ in }
        XCTAssertEqual(wifi.joins, [true])
    }

    @MainActor func testAlreadyJoinedWithoutSSIDPermissionAndManualNetwork() async throws {
        let wifi = CameraWiFiDouble()
        wifi.route = .unknown
        wifi.associated = true
        let gate = CameraNetworkGate(wifi, poll: .milliseconds(1))
        try await gate.wait(for: sample, remember: false, until: .now.advanced(by: .seconds(1))) { _,_ in }
        XCTAssertFalse(gate.verified)
        XCTAssertEqual(wifi.joins, [false])
        wifi.route = .ready
        try await gate.wait(for: nil, remember: true, until: .now.advanced(by: .seconds(1))) { _,_ in }
        XCTAssertEqual(wifi.joins.count, 1)
    }

    @MainActor func testNoRepetitiveSystemRequestsWhenNetworkIsAbsentOrDenied() async {
        for fault in [CameraWiFiIssue.denied, .invalid, .pending, .unavailable] {
            let wifi = CameraWiFiDouble()
            wifi.route = .offline
            wifi.fault = fault
            let gate = CameraNetworkGate(wifi, poll: .milliseconds(2))
            do {
                try await gate.wait(for: sample, remember: true, until: .now.advanced(by: .milliseconds(70))) { _,_ in }
                XCTFail("Should not start a session")
            } catch {
                XCTAssertEqual(error as? CameraWiFiIssue, fault)
            }
            XCTAssertEqual(wifi.joins, [true])
        }
    }

    @MainActor func testOnlyPreviouslyApprovedNetworkGetsBoundedRejoin() async throws {
        for retained in [true,false] {
            let wifi = CameraWiFiDouble()
            wifi.approved = retained
            wifi.route = .other
            let gate = CameraNetworkGate(wifi, poll: .milliseconds(4), retryDelays: [.milliseconds(3), .milliseconds(3)])
            do {
                try await gate.wait(for: sample, remember: true, until: .now.advanced(by: .milliseconds(150))) { _,_ in }
                XCTFail("No route to the camera")
            } catch { XCTAssertEqual(error as? CameraWiFiIssue, .timeout) }
            XCTAssertEqual(wifi.joins.count, retained ? 3 : 1)
        }
    }

    @MainActor private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        while !condition() {
            if ContinuousClock.now >= deadline { throw CameraWiFiIssue.timeout }
            try await Task.sleep(for: .milliseconds(15))
        }
    }

    @MainActor func testNoSessionUntilWakeThenAutoRejoinAndRemember() async throws {
        let wifi = CameraWiFiDouble()
        wifi.route = .other
        let vault = CameraNetworkVault(account: UUID().uuidString)
        var starts = 0
        let store = CameraStore(library: Library(catalog: .temporaryDirectory.appending(path: UUID().uuidString)),
                                wifi: wifi, vault: vault, createSession: { _ in
            starts += 1
            return CameraSession(command: DemoWire(), event: DemoWire())
        })
        defer { store.disconnect(abrupt: true); _ = vault.clear() }
        store.connect(network: sample)
        try await wait { store.waitingForWiFi }
        XCTAssertEqual(starts, 0)
        XCTAssertNil(vault.load())
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)
        wifi.route = .ready
        try await wait { store.online }
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(vault.load(), sample)
        wifi.route = .offline
        wifi.pathChanged?()
        try await wait { store.waitingForWiFi && store.reconnecting }
        XCTAssertEqual(starts, 1)
        wifi.route = .ready
        try await wait { store.online }
        XCTAssertEqual(starts, 2)
        XCTAssertEqual(wifi.joins, [true,true])
        store.disconnect(abrupt: true)
        store.connectSaved()
        try await wait { store.online }
        XCTAssertEqual(starts, 3)
        XCTAssertEqual(wifi.joins.count, 2)
        store.disconnect(abrupt: true)
        store.forgetNetwork()
        XCTAssertEqual(wifi.removed, [sample.ssid])
        XCTAssertNil(vault.load())
        XCTAssertNil(store.savedSSID)
    }

    @MainActor func testRouterRemembersOnlyAfterHandshakeAndDoesNotJoinAP() async throws {
        let suite = "router-" + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        let vault = CameraNetworkVault(account: suite)
        let wifi = CameraWiFiDouble()
        let address = "192.168.19.36"
        var endpoints = [String]()
        let library = Library(catalog: .temporaryDirectory.appending(path: UUID().uuidString))
        XCTAssertTrue(vault.save(sample))
        func newStore() -> CameraStore {
            CameraStore(library: library, wifi: wifi, vault: vault, preferences: prefs, createSession: { ip in
                endpoints.append(ip)
                return CameraSession(command: DemoWire(), event: DemoWire())
            })
        }
        let first = newStore()
        defer { first.disconnect(abrupt: true); prefs.removePersistentDomain(forName: suite); _ = vault.clear() }
        first.connect(router: "8.8.8.8")
        XCTAssertNil(first.savedRouter)
        XCTAssertTrue(endpoints.isEmpty)
        first.connect(router: address)
        try await wait { first.online }
        XCTAssertTrue(first.usingRouter)
        XCTAssertEqual(first.savedRouter, address)
        first.disconnect(abrupt: true)
        let restored = newStore()
        defer { restored.disconnect(abrupt: true) }
        XCTAssertTrue(restored.quickRouter)
        restored.quickConnect()
        try await wait { restored.online }
        XCTAssertEqual(endpoints, [address, address])
        XCTAssertTrue(wifi.joins.isEmpty)
        restored.disconnect(abrupt: true)
        restored.forgetRouter()
        XCTAssertFalse(restored.quickRouter)
        XCTAssertEqual(vault.load(), sample)
        XCTAssertEqual(restored.hotspotAddress, sample.address)
    }

    @MainActor func testSmartRouteLaunchAndRememberedRawReceiver() async throws {
        let id = UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: id))
        let vault = CameraNetworkVault(account: id)
        let wifi = CameraWiFiDouble()
        let router = "192.168.8.32"
        let library = Library(catalog: .temporaryDirectory.appending(path: id))
        var starts = [String]()
        var routerUnavailable = false
        func store() -> CameraStore {
            CameraStore(library: library, wifi: wifi, vault: vault, preferences: prefs, createSession: { address in
                starts.append(address)
                if routerUnavailable && address == router {
                    return CameraSession(command: UnreachableCameraWire(), event: UnreachableCameraWire())
                }
                return CameraSession(command: DemoWire(), event: DemoWire())
            })
        }
        let first = store()
        defer { first.disconnect(abrupt: true); prefs.removePersistentDomain(forName: id); _ = vault.clear() }
        first.connect(network: sample)
        try await wait { first.online }
        first.rememberAutoImport(true)
        first.connectOnLaunch = true
        first.disconnect(abrupt: true)
        first.connect(router: router)
        try await wait { first.online }
        XCTAssertTrue(first.auto)
        first.disconnect(abrupt: true)
        let app = store()
        defer { app.disconnect(abrupt: true) }
        wifi.subnet = false
        // 手机已在相机热点，不因上一次使用过 STA 而切网。
        app.connectAtLaunch()
        try await wait { app.online }
        XCTAssertTrue(app.auto)
        XCTAssertEqual(starts.last, sample.address)
        app.rememberAutoImport(false)
        app.disconnect(abrupt: true)
        app.connectAtLaunch()
        XCTAssertFalse(app.connecting)
        // 回家后从当前子网尝试相同的机身，成功时不触发系统加入请求。
        wifi.route = .other
        wifi.subnet = true
        app.quickConnect()
        try await wait { app.online }
        XCTAssertTrue(app.usingRouter)
        XCTAssertFalse(app.auto)
        XCTAssertTrue(wifi.joins.isEmpty)
        app.disconnect(abrupt: true)
        routerUnavailable = true
        wifi.readyOnJoin = true
        app.quickConnect()
        try await wait { app.online }
        XCTAssertFalse(app.usingRouter)
        XCTAssertEqual(starts.suffix(2), [router, sample.address])
        XCTAssertEqual(wifi.joins, [true])
        app.disconnect(abrupt: true)
        // 保存的机身身份发生变化时不接受静默切换。
        prefs.set(Data([1,2,3]), forKey: "lastHotspotBody")
        app.quickConnect()
        try await wait { !app.connecting }
        XCTAssertFalse(app.online)
        XCTAssertFalse(app.auto)
        XCTAssertTrue(app.message?.contains("相机已更换") == true)
    }

    @MainActor func testCancelAndBackgroundDoNotStartStaleSessions() async throws {
        let wifi = CameraWiFiDouble()
        wifi.route = .offline
        var starts = 0
        let vault = CameraNetworkVault(account: UUID().uuidString)
        let store = CameraStore(library: Library(catalog: .temporaryDirectory.appending(path: UUID().uuidString)),
                                wifi: wifi, vault: vault, createSession: { _ in
            starts += 1
            return CameraSession(command: DemoWire(), event: DemoWire())
        })
        defer { store.disconnect(abrupt: true); _ = vault.clear() }
        store.connect(network: sample, remember: false)
        try await wait { store.waitingForWiFi }
        store.disconnect()
        wifi.route = .ready
        wifi.pathChanged?()
        try await Task.sleep(for: .milliseconds(720))
        XCTAssertFalse(store.online || store.connecting || store.waitingForWiFi)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
        XCTAssertEqual(starts, 0)
        wifi.route = .other
        store.connect(network: sample, remember: false)
        try await wait { store.waitingForWiFi }
        store.applicationActive(false)
        wifi.route = .ready
        try await Task.sleep(for: .milliseconds(720))
        XCTAssertEqual(starts, 0)
        store.applicationActive(true)
        try await wait { store.online }
        XCTAssertEqual(starts, 1)
        XCTAssertNil(vault.load())
    }
}
