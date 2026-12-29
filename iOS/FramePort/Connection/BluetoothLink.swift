import CoreBluetooth
import SwiftUI

struct Nearby: Identifiable {
    let peripheral: CBPeripheral
    let name: String
    let strength: Int
    var id: UUID { peripheral.identifier }
}

final class BluetoothLink: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published private(set) var devices = [Nearby]()
    @Published private(set) var connected: String?
    @Published private(set) var connecting: UUID?
    @Published private(set) var battery: UInt8?
    @Published private(set) var scanning = false
    @Published private(set) var message = "开启相机的「配对（Bluetooth）→ 开始配对」，再搜索附近的相机。"
    private var manager: CBCentralManager?
    private var current: CBPeripheral?
    private var deadline: DispatchWorkItem?
    private var wantsScan = false
    private let lastID = "lastNikonPeripheral"
    private var foreground = true
    private var requested: UUID?
    private var lastConnected: UUID?
    private var retries: [Date] = []
    private var previous: UUID? { UserDefaults.standard.string(forKey: lastID).flatMap(UUID.init(uuidString:)) }
    var canReconnect: Bool { previous != nil }
    private let deviceInfo = CBUUID(string: "180A")
    private let power = CBUUID(string: "180F")
    private let level = CBUUID(string: "2A19")
    private let model = CBUUID(string: "2A24")

    func search() {
        requested = nil
        lastConnected = nil
        wantsScan = true
        startCentral()
    }

    func reconnectLast() {
        guard let previous, current == nil else { return }
        stopSearch()
        requested = previous
        connecting = previous
        message = "正在查找上次连接的相机…"
        startCentral()
    }

    func setForeground(_ active: Bool) {
        foreground = active
        if !active { stopSearch() }
        else if lastConnected != nil && current == nil && deadline == nil { recover() }
    }

    private func startCentral() {
        if let manager { centralManagerDidUpdateState(manager) }
        else {
            // 用户首次点击搜索时才触发蓝牙权限。所有回调都在主队列上更新。
            manager = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central.state == .poweredOn else {
            if central.state == .unknown { return }
            deadline?.cancel()
            deadline = nil
            scanning = false
            current?.delegate = nil
            current = nil
            connecting = nil
            connected = nil
            battery = nil
            switch central.state {
            case .unsupported, .unauthorized:
                lastConnected = nil
                requested = nil
                wantsScan = false
                message = central.state == .unsupported ? "此设备不支持低功耗蓝牙，请用 iPhone 真机连接。" : "请到 iPhone 设置中允许\(Brand.name)使用蓝牙。"
            default: message = "请先在 iPhone 设置中打开蓝牙。"
            }
            return
        }
        if let id = requested, current == nil {
            requested = nil
            guard let peripheral = central.retrievePeripherals(withIdentifiers: [id]).first else {
                connecting = nil
                lastConnected = nil
                message = "找不到上次的蓝牙设备，请重新搜索。"
                return
            }
            link(Nearby(peripheral: peripheral, name: peripheral.name ?? "上次的相机", strength: 0))
            return
        }
        if lastConnected != nil && current == nil { recover(); return }
        guard wantsScan, current == nil else { return }
        devices.removeAll()
        message = "正在寻找附近的尼康相机…"
        scanning = true
        central.scanForPeripherals(withServices: nil)
        deadline?.cancel()
        let timer = DispatchWorkItem { [weak self] in self?.stopSearch() }
        deadline = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: timer)
    }

    func stopSearch() {
        wantsScan = false
        if scanning { deadline?.cancel(); deadline = nil }
        if manager?.state == .poweredOn { manager?.stopScan() }
        if scanning { message = devices.isEmpty ? "未找到相机，请靠近机身并确认它正在等待配对。" : "请选择要连接的相机。" }
        scanning = false
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard scanning else { return }
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        let label = name.uppercased().replacingOccurrences(of: " ", with: "")
        guard label.contains("NIKON") || label.hasPrefix("Z50") || label.hasPrefix("Z_50")
                || peripheral.identifier.uuidString == UserDefaults.standard.string(forKey: lastID) else { return }
        guard !devices.contains(where: { $0.id == peripheral.identifier }) else { return }
        devices.append(Nearby(peripheral: peripheral, name: name.isEmpty ? "上次的相机" : name, strength: RSSI.intValue))
        devices.sort { $0.strength > $1.strength }
    }

    func link(_ item: Nearby) {
        guard let manager, manager.state == .poweredOn, current == nil else { return }
        stopSearch()
        current = item.peripheral
        connecting = item.id
        message = "正在连接 \(item.name)…"
        manager.connect(item.peripheral)
        deadline?.cancel()
        let timer = DispatchWorkItem { [weak self] in
            guard let self, self.connecting == item.id else { return }
            self.ended(item.peripheral, reason: "连接超时，请重新打开相机配对画面。")
            self.manager?.cancelPeripheralConnection(item.peripheral)
        }
        deadline = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: timer)
    }

    func disconnect() {
        deadline?.cancel()
        deadline = nil
        lastConnected = nil
        requested = nil
        retries = []
        stopSearch()
        current?.delegate = nil
        if let current { manager?.cancelPeripheralConnection(current) }
        connected = nil
        current = nil
        connecting = nil
        battery = nil
        message = "蓝牙已断开"
    }

    private func ended(_ peripheral: CBPeripheral, reason: String) {
        guard peripheral == current else { return }
        deadline?.cancel()
        deadline = nil
        current?.delegate = nil
        current = nil
        connecting = nil
        connected = nil
        battery = nil
        message = reason
        if lastConnected == peripheral.identifier { recover() }
    }

    private func recover() {
        guard let id = lastConnected, current == nil, deadline == nil else { return }
        let delays = [1, 2, 5]
        retries.removeAll { Date().timeIntervalSince($0) > 80 }
        guard retries.count < delays.count else {
            lastConnected = nil
            connecting = nil
            message = "蓝牙恢复失败，请靠近机身后重试。Wi-Fi 传图可独立使用。"
            return
        }
        connecting = id
        guard foreground, manager?.state == .poweredOn else { message = "等待恢复蓝牙连接"; return }
        let retry = DispatchWorkItem { [weak self] in
            guard let self, self.lastConnected == id, self.current == nil else { return }
            self.deadline = nil
            guard self.foreground else { return }
            self.retries.append(Date())
            self.requested = id
            self.startCentral()
        }
        message = "正在恢复蓝牙连接 \(retries.count + 1)/\(delays.count)"
        deadline = retry
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(delays[retries.count]), execute: retry)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral == current else { central.cancelPeripheralConnection(peripheral); return }
        deadline?.cancel()
        deadline = nil
        lastConnected = peripheral.identifier
        connecting = nil
        connected = peripheral.name ?? devices.first(where: { $0.id == peripheral.identifier })?.name ?? "相机"
        UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: lastID)
        message = "蓝牙链路已连接。传图与遥控还需连接相机 Wi‑Fi。"
        peripheral.delegate = self
        peripheral.discoverServices([deviceInfo, power])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        ended(peripheral, reason: "连接失败，请检查机身是否正在连接其他应用。")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        ended(peripheral, reason: "蓝牙已断开")
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral == current else { return }
        for service in peripheral.services ?? [] {
            peripheral.discoverCharacteristics(service.uuid == power ? [level] : [model], for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral == current else { return }
        for c in service.characteristics ?? [] where c.properties.contains(.read) { peripheral.readValue(for: c) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral == current, let bytes = characteristic.value, error == nil else { return }
        if characteristic.uuid == level, let percent = bytes.first, percent <= 100 { battery = percent }
        if characteristic.uuid == model, let label = String(data: bytes, encoding: .utf8), !label.isEmpty { connected = label }
    }
}
