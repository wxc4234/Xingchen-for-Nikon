import Foundation
import Darwin
import Network
import NetworkExtension
import Security

struct CameraNetwork: Codable, Equatable, Sendable {
    let ssid: String
    let password: String
    let address: String

    init(ssid: String, password: String, address: String = "192.168.1.1") {
        self.ssid = ssid
        self.password = password
        self.address = address
    }

    var validation: String? {
        guard (1...32).contains(ssid.utf8.count), !ssid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              ssid.rangeOfCharacter(from: .controlCharacters) == nil else { return "请核对机身上的网络名称（SSID）。" }
        guard (8...63).contains(password.utf8.count), password.utf8.allSatisfy({ (32...126).contains($0) }) else {
            return "请核对 Wi-Fi 密码，需要 8 至 63 个英文字符、数字或符号。"
        }
        return CameraAddress.valid(address) ? nil : "请输入相机的局域网 IPv4 地址。"
    }
}

// 网络名和密码一起存入仅限本机、解锁后可读的钥匙串项。失败时不降级写入偏好设置。
struct CameraNetworkVault {
    let account: String
    init(account: String = "last-camera") { self.account = account }

    private var key: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "FramePort") + ".camera.wifi",
         kSecAttrAccount as String: account]
    }

    func load() -> CameraNetwork? {
        var query = key
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let value = try? JSONDecoder().decode(CameraNetwork.self, from: data),
              value.validation == nil else { return nil }
        return value
    }

    func save(_ value: CameraNetwork) -> Bool {
        guard value.validation == nil, let data = try? JSONEncoder().encode(value) else { return false }
        let fields: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: data
        ]
        let status = SecItemUpdate(key as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            return SecItemAdd(key.merging(fields) { _, v in v } as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    func clear() -> Bool {
        let status = SecItemDelete(key as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

enum CameraWiFiState: Equatable {
    case offline, other, unknown, ready
}

enum CameraWiFiIssue: LocalizedError, Equatable {
    case denied, invalid, unavailable, pending, timeout, inactive
    var errorDescription: String? {
        switch self {
        case .denied: "未获准加入热点。准备好后再点连接，或选用当前 Wi-Fi。"
        case .invalid: "请重新核对相机上的网络名称和密码，注意大小写。"
        case .pending: "iPhone 正在处理上一次加入请求，请完成系统确认后再试。"
        case .unavailable: "iPhone 没能加入热点。请唤醒相机并核对 Wi-Fi 密码，也可通过当前 Wi-Fi 连接。"
        case .timeout: "没有等到相机热点。请半按快门，确认相机 Wi-Fi 已开启，再点连接。"
        case .inactive: "请回到星辰再连接相机。"
        }
    }
}

@MainActor
protocol CameraWiFiLink: AnyObject {
    var pathChanged: (() -> Void)? { get set }
    func state(for network: CameraNetwork?) async -> CameraWiFiState
    func join(_ network: CameraNetwork, remember: Bool) async throws -> Bool
    func configured(_ ssid: String) async -> Bool
    func onLocalSubnet(_ address: String) -> Bool?
    func forget(_ ssid: String)
}

@MainActor
final class SystemCameraWiFi: CameraWiFiLink {
    private let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
    private var hasPath: Bool?
    private var interfaces = Set<String>()
    var pathChanged: (() -> Void)?

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            let names = Set(path.availableInterfaces.filter { $0.type == .wifi }.map(\.name))
            Task { @MainActor in
                self?.hasPath = available
                self?.interfaces = names
                self?.pathChanged?()
            }
        }
        monitor.start(queue: DispatchQueue(label: "FramePort.camera.wifi"))
    }

    deinit { monitor.cancel() }

    func state(for network: CameraNetwork?) async -> CameraWiFiState {
        #if HOTSPOT
        if let network {
            // 有权读取星辰配置的网络。其他 Wi-Fi 可能返回 nil，不索要定位权限。
            if let current = await NEHotspotNetwork.fetchCurrent() {
                return current.ssid == network.ssid ? .ready : .other
            }
            return hasPath == false ? .offline : .unknown
        }
        #endif
        return hasPath == false ? .offline : .ready
    }

    // 仅比较本机 Wi-Fi 地址、掩码和用户已保存的相机地址，不枚举局域网设备。
    func onLocalSubnet(_ address: String) -> Bool? {
        guard hasPath != false else { return false }
        var list: UnsafeMutablePointer<ifaddrs>?
        var remote = in_addr()
        guard inet_pton(AF_INET, address, &remote) == 1, getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(first) }
        var checked = false
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let item = entry.pointee
            guard interfaces.contains(String(cString: item.ifa_name)),
                  let raw = item.ifa_addr, let mask = item.ifa_netmask,
                  raw.pointee.sa_family == AF_INET else { continue }
            let local = raw.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            let bits = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            guard bits != 0 else { continue }
            checked = true
            if local != remote.s_addr && (local & bits) == (remote.s_addr & bits) { return true }
        }
        return checked ? false : nil
    }

    // apply 成功只代表已提交配置，仍要等到热点关联，再由 PTP 确认机身。
    func join(_ network: CameraNetwork, remember: Bool) async throws -> Bool {
        #if HOTSPOT
        guard network.validation == nil else { throw CameraWiFiIssue.invalid }
        let config = NEHotspotConfiguration(ssid: network.ssid, passphrase: network.password, isWEP: false)
        config.joinOnce = !remember
        do {
            try await NEHotspotConfigurationManager.shared.apply(config)
            return false
        } catch {
            let failure = error as NSError
            guard failure.domain == NEHotspotConfigurationErrorDomain else { throw CameraWiFiIssue.unavailable }
            switch NEHotspotConfigurationError(rawValue: failure.code) {
            case .alreadyAssociated: return true
            case .userDenied, .userUnauthorized, .systemDenied: throw CameraWiFiIssue.denied
            case .invalid, .invalidSSID, .invalidWPAPassphrase: throw CameraWiFiIssue.invalid
            case .pending: throw CameraWiFiIssue.pending
            case .applicationIsNotInForeground: throw CameraWiFiIssue.inactive
            default: throw CameraWiFiIssue.unavailable
            }
        }
        #else
        throw CameraWiFiIssue.unavailable
        #endif
    }

    func configured(_ ssid: String) async -> Bool {
        #if HOTSPOT
        let names = await NEHotspotConfigurationManager.shared.configuredSSIDs()
        return names.contains(ssid)
        #else
        return false
        #endif
    }

    func forget(_ ssid: String) {
        #if HOTSPOT
        NEHotspotConfigurationManager.shared.removeConfiguration(forSSID: ssid)
        #endif
    }
}

// 等待热点不占用机身握手次数。仅对曾连接成功且系统仍记录的网络低频补试。
@MainActor
final class CameraNetworkGate {
    private let wifi: any CameraWiFiLink
    private let poll: Duration
    private var requested = false
    private let previouslyApproved: Bool
    private var retryDelays: [Duration]
    private var retryAt: ContinuousClock.Instant?
    private var alreadyAssociated = false
    private(set) var verified = false

    init(_ wifi: any CameraWiFiLink, poll: Duration = .milliseconds(650), retryDelays: [Duration] = []) {
        self.wifi = wifi
        self.poll = poll
        self.retryDelays = retryDelays
        previouslyApproved = !retryDelays.isEmpty
    }

    func wait(for network: CameraNetwork?, remember: Bool, until deadline: ContinuousClock.Instant,
              update: (String, Bool) -> Void) async throws {
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            let state = await wifi.state(for: network)
            try Task.checkCancellation()
            if state == .ready {
                verified = network != nil
                return
            }
            // iOS 对手工加入的网络不一定返回 SSID。只有系统明确告知已关联时才允许继续。
            if state == .unknown && alreadyAssociated { return }
            if state == .offline || state == .other { alreadyAssociated = false }
            if let network, let retryAt, ContinuousClock.now >= retryAt {
                self.retryAt = nil
                let configured = await wifi.configured(network.ssid)
                try Task.checkCancellation()
                if configured { requested = false }
            }
            if let network, !requested {
                requested = true
                update("正在加入相机 Wi-Fi，请留意系统确认", false)
                do {
                    alreadyAssociated = try await wifi.join(network, remember: remember)
                } catch CameraWiFiIssue.unavailable {
                    // 无线电在待机时不可用，原有系统配置仍可能随唤醒自动连上。
                    if !remember || !previouslyApproved { throw CameraWiFiIssue.unavailable }
                }
                try Task.checkCancellation()
                if remember, !retryDelays.isEmpty {
                    retryAt = .now.advanced(by: retryDelays.removeFirst())
                }
                continue
            }
            update(network == nil ? "等待 Wi-Fi 连接，半按快门唤醒相机" : "等待相机热点，半按快门唤醒后会自动继续", true)
            try await Task.sleep(for: poll)
        }
        throw CameraWiFiIssue.timeout
    }
}
