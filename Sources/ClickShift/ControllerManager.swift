import CoreBluetooth
import Foundation

/// One known Zwift controller. Kept across disconnects so we can reconnect to the same peripheral.
final class Controller: Identifiable {
    enum State: String { case connecting = "Connecting…", ready = "Ready", reconnecting = "Reconnecting…" }

    let peripheral: CBPeripheral
    let kind: ControllerKind
    var id: UUID { peripheral.identifier }
    var state = State.connecting
    var syncRx: CBCharacteristic?
    var battery: Int?
    var pressed = Set<ControllerButton>()
    var unknownBits: UInt64 = 0
    /// Bindings sent for held buttons, kept so a mapping change mid-press still releases what was pressed.
    var held: [ControllerButton: (at: Date, binding: KeyBinding)] = [:]
    var repeatTimer: Timer?
    var keepAliveTimer: Timer?
    var disconnects = 0
    var connectedAt: Date?
    var loggedVendorMessage = false

    init(peripheral: CBPeripheral, kind: ControllerKind) {
        self.peripheral = peripheral
        self.kind = kind
    }
}

final class ControllerManager: NSObject, ObservableObject {
    @Published private(set) var bluetoothStatus = "Starting…"
    @Published private(set) var isScanning = false
    @Published private(set) var controllers: [Controller] = []
    @Published private(set) var log: [String] = []
    @Published var accessibilityGranted = KeyEmitter.isTrusted

    @Published var enabled = UserDefaults.standard.object(forKey: "enabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(enabled, forKey: "enabled") }
    }
    /// Where button presses go: key presses to the app in focus, or OpenBikeControl over the local network.
    @Published var output = OutputMode(rawValue: UserDefaults.standard.string(forKey: "output") ?? "") ?? .keyboard {
        didSet {
            guard output != oldValue else { return }
            UserDefaults.standard.set(output.rawValue, forKey: "output")
            known.values.forEach { releaseAll($0, mode: oldValue) }
            applyOutput()
        }
    }
    /// Number of trainer apps connected over OpenBikeControl.
    @Published private(set) var networkClients = 0

    /// Buttons currently held on any controller (used to highlight rows in the UI).
    @Published private(set) var pressedButtons = Set<ControllerButton>()
    /// Last controller kind seen, so the mapping UI shows the right buttons while disconnected.
    @Published private(set) var lastKind = ControllerKind(rawValue: UserDefaults.standard.string(forKey: "lastKind") ?? "") ?? .clickV1

    /// Like a keyboard: after this delay a held button repeats its key at this interval.
    private let repeatDelay: TimeInterval = 0.35
    /// Shortest key press we emit; games that poll keyboard state can miss shorter ones.
    private let minPress: TimeInterval = 0.04

    private var central: CBCentralManager!
    private var known: [UUID: Controller] = [:]
    private let logFile = FileLog()
    private let network = OpenBikeControlServer()
    private var legacyHandshake: Bool { UserDefaults.standard.bool(forKey: "legacyHandshake") }
    private var verboseLog: Bool { UserDefaults.standard.bool(forKey: "verboseLog") }

    override init() {
        super.init()
        // First regular log line (the file already carries it as its own header).
        log = ["\(Date().formatted(date: .omitted, time: .standard))  \(FileLog.header)"]
        central = CBCentralManager(delegate: self, queue: .main)
        network.onLog = { [weak self] in self?.append($0) }
        network.onClientsChange = { [weak self] in self?.networkClients = $0 }
        applyOutput()
    }

    private func applyOutput() {
        if output == .network { network.start(); syncNetworkStatus() } else { network.stop() }
    }

    private func syncNetworkStatus() {
        let ready = known.values.filter { $0.state == .ready }
        network.setStatus(battery: ready.compactMap(\.battery).min(), connected: !ready.isEmpty)
    }

    // MARK: Mapping

    func binding(for b: ControllerButton) -> KeyBinding { MappingStore.get(b) }

    func setBinding(_ k: KeyBinding, for b: ControllerButton) {
        objectWillChange.send()
        MappingStore.set(k, for: b)
    }

    func resetMappings() {
        objectWillChange.send()
        MappingStore.reset()
    }

    // MARK: Scanning / connection

    func startScan() {
        guard central.state == .poweredOn, !isScanning else { return }
        // No service filter: controllers are identified by Zwift manufacturer data.
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        isScanning = true
        append("Scanning for Zwift Click…")
    }

    func stopScan() {
        central.stopScan()
        isScanning = false
    }

    /// Disconnects and forgets all controllers. Press Scan to find them again.
    func disconnectAll() {
        let all = Array(known.values)
        known.removeAll()
        for c in all {
            endSession(c)
            central.cancelPeripheralConnection(c.peripheral)
        }
        stopScan()
        refresh()
        append("Disconnected all controllers")
    }

    private func append(_ line: String) {
        let ts = Date().formatted(date: .omitted, time: .standard)
        log.insert("\(ts)  \(line)", at: 0)
        if log.count > FileLog.maxLines { log.removeLast(log.count - FileLog.maxLines) }
        logFile.write(line)
    }

    private func refresh() {
        controllers = known.values.sorted { $0.kind.rawValue < $1.kind.rawValue }
        syncNetworkStatus()
    }

    // MARK: Button handling — buttons behave like keyboard keys

    private func handle(_ buttons: Set<ControllerButton>, unknownBits: UInt64, on c: Controller) {
        // Logged only when they change, so repeated messages can't flood the 100-line log.
        if unknownBits != c.unknownBits {
            c.unknownBits = unknownBits
            if unknownBits != 0 { append(String(format: "Unknown button bits pressed: 0x%04llX", unknownBits)) }
        }
        guard buttons != c.pressed else { return } // device re-sends identical states

        let released = c.pressed.subtracting(buttons)
        let newlyPressed = buttons.subtracting(c.pressed)
        c.pressed = buttons
        pressedButtons = Set(known.values.flatMap(\.pressed))
        append(buttons.isEmpty ? "released" : buttons.map(\.title).sorted().joined(separator: " + "))

        accessibilityGranted = KeyEmitter.isTrusted
        if output == .network {
            // Send releases even when disabled, so a held button can't get stuck in the trainer app.
            network.send(OBC.buttonState(released.map { ($0.obcAction.rawValue, false) }
                                         + (enabled ? newlyPressed : []).map { ($0.obcAction.rawValue, true) }))
            return
        }
        // Release even when disabled, so a held key or modifier can never get stuck.
        for b in released { keyUp(b, on: c) }
        guard enabled else { return }

        for b in newlyPressed {
            let k = binding(for: b)
            guard !k.isNone else { continue }
            c.held[b] = (Date(), k)
            KeyEmitter.press(k)
            append(accessibilityGranted
                   ? "→ \(k.name)\(k.key.isNone ? " (held)" : "")"
                   : "→ \(k.name) NOT sent: Accessibility permission missing")
        }

        // Only regular keys repeat; modifiers simply stay down while the button is held.
        c.repeatTimer?.invalidate()
        c.repeatTimer = nil
        guard c.held.values.contains(where: { !$0.binding.key.isNone }) else { return }
        c.repeatTimer = Timer.scheduledTimer(withTimeInterval: repeatDelay, repeats: true) { [weak self, weak c] _ in
            guard let self, let c, self.enabled else { return }
            for (_, h) in c.held where !h.binding.key.isNone {
                KeyEmitter.postKey(of: h.binding, down: true, autorepeat: true)
            }
        }
    }

    private func keyUp(_ b: ControllerButton, on c: Controller) {
        guard let h = c.held.removeValue(forKey: b) else { return }
        let wait = minPress - Date().timeIntervalSince(h.at)
        if wait > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { KeyEmitter.release(h.binding) }
        } else {
            KeyEmitter.release(h.binding)
        }
    }

    private func releaseAll(_ c: Controller, mode: OutputMode? = nil) {
        c.repeatTimer?.invalidate()
        c.repeatTimer = nil
        if (mode ?? output) == .network {
            network.send(OBC.buttonState(c.pressed.map { ($0.obcAction.rawValue, false) }))
        }
        for b in c.pressed { keyUp(b, on: c) } // no-op for buttons that never sent a key
        c.pressed = []
        pressedButtons = Set(known.values.flatMap(\.pressed))
    }

    private func write(_ bytes: [UInt8], to c: Controller) {
        guard let ch = c.syncRx else { return }
        let type: CBCharacteristicWriteType = ch.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        c.peripheral.writeValue(Data(bytes), for: ch, type: type)
        if verboseLog { logFile.write("tx: \(Self.hex(bytes))") }
    }

    /// Sends the handshake packets a short pause apart, then starts the keepalive.
    private func startSession(_ c: Controller) {
        let legacy = legacyHandshake
        for (i, packet) in c.kind.handshake(legacy: legacy).enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.1) { [weak self, weak c] in
                guard let self, let c, c.state == .ready else { return }
                self.write(packet, to: c)
            }
        }
        c.keepAliveTimer?.invalidate()
        guard let keepAlive = c.kind.keepAlive(legacy: legacy) else { return }
        c.keepAliveTimer = Timer.scheduledTimer(withTimeInterval: Zwift.keepAliveInterval, repeats: true) { [weak self, weak c] _ in
            guard let self, let c, c.state == .ready else { return }
            self.write(keepAlive, to: c)
        }
    }

    private func endSession(_ c: Controller) {
        c.keepAliveTimer?.invalidate()
        c.keepAliveTimer = nil
        releaseAll(c)
    }

    private static func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined(separator: " ") }
}

// MARK: - CBCentralManagerDelegate

extension ControllerManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            bluetoothStatus = "Bluetooth on"
            // Re-issue pending connections (e.g. after Bluetooth was toggled), else scan.
            known.values.forEach { central.connect($0.peripheral) }
            if known.isEmpty { startScan() }
        case .poweredOff: bluetoothStatus = "Bluetooth is off"; isScanning = false
        case .unauthorized: bluetoothStatus = "Bluetooth permission denied (System Settings › Privacy › Bluetooth)"
        case .unsupported: bluetoothStatus = "Bluetooth LE not supported"
        default: bluetoothStatus = "Bluetooth unavailable"
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard known[peripheral.identifier] == nil,
              let mfg = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
              let kind = ControllerKind.from(manufacturerData: mfg) else { return }

        let c = Controller(peripheral: peripheral, kind: kind)
        lastKind = kind
        UserDefaults.standard.set(kind.rawValue, forKey: "lastKind")
        known[peripheral.identifier] = c
        peripheral.delegate = self
        append("Found \(kind.rawValue) (RSSI \(RSSI)) – connecting")
        stopScan()
        central.connect(peripheral)
        refresh()
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard let c = known[peripheral.identifier] else { return }
        c.connectedAt = Date()
        append("Connected to \(c.kind.rawValue)")
        peripheral.discoverServices([c.kind.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard let c = known[peripheral.identifier] else { return }
        append("Connect failed: \(error?.localizedDescription ?? "unknown") – retrying")
        c.state = .reconnecting
        refresh()
        central.connect(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard let c = known[peripheral.identifier] else { return } // forgotten via Disconnect all
        endSession(c)
        c.disconnects += 1
        c.state = .reconnecting
        let uptime = c.connectedAt.map { String(format: " after %.0fs", Date().timeIntervalSince($0)) } ?? ""
        let reason = error.map { ": \($0.localizedDescription)" } ?? ""
        append("\(c.kind.rawValue) disconnected\(uptime)\(reason) (#\(c.disconnects)) – reconnecting")
        refresh()
        // A pending connect never times out; CoreBluetooth reconnects as soon as the controller advertises.
        central.connect(peripheral)
    }
}

// MARK: - CBPeripheralDelegate

extension ControllerManager: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let c = known[peripheral.identifier] else { return }
        guard let service = peripheral.services?.first(where: { $0.uuid == c.kind.service }) else {
            append("Zwift service not found – update firmware in Zwift Companion")
            central.cancelPeripheralConnection(peripheral)
            return
        }
        peripheral.discoverCharacteristics([Zwift.asyncChar, Zwift.syncRxChar, Zwift.syncTxChar], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let c = known[peripheral.identifier], let chars = service.characteristics else { return }
        let async = chars.first { $0.uuid == Zwift.asyncChar }
        let syncTx = chars.first { $0.uuid == Zwift.syncTxChar }
        c.syncRx = chars.first { $0.uuid == Zwift.syncRxChar }
        guard let async, let syncTx, c.syncRx != nil else {
            append("Zwift characteristics missing")
            central.cancelPeripheralConnection(peripheral)
            return
        }
        peripheral.setNotifyValue(true, for: async)
        peripheral.setNotifyValue(true, for: syncTx) // handshake is sent once this is confirmed
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard let c = known[peripheral.identifier] else { return }
        if let error {
            append("Subscribe failed: \(error.localizedDescription)")
            return
        }
        // Subscribe first, then say "RideOn".
        guard characteristic.uuid == Zwift.syncTxChar, c.state != .ready else { return }
        c.state = .ready
        startSession(c)
        c.loggedVendorMessage = false
        append("\(c.kind.rawValue) ready – press a button")
        refresh()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let c = known[peripheral.identifier], let data = characteristic.value else { return }
        let bytes = [UInt8](data)
        // Diagnostics: `defaults write io.github.andriitrebukhin.clickshift verboseLog -bool true`
        if verboseLog {
            logFile.write("rx \(characteristic.uuid.uuidString.prefix(8)): \(Self.hex(bytes))")
        }
        switch ZwiftParser.parse(bytes, kind: c.kind) {
        case let .buttons(buttons, unknownBits):
            handle(buttons, unknownBits: unknownBits, on: c)
        case let .battery(level):
            if c.battery != level { c.battery = level; refresh() }
        case .vendorMessage:
            // Logged for diagnosis only. (Earlier versions reset the device here, which caused reconnect loops.)
            if !c.loggedVendorMessage {
                c.loggedVendorMessage = true
                logFile.write("vendor message: \(Self.hex(bytes))")
            }
        case .ignored:
            break
        }
    }
}

/// Keeps the latest `maxLines` log lines in ~/Library/Logs/ClickShift.log, under a fixed header line.
final class FileLog {
    static let maxLines = 100
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/ClickShift.log")
    static let displayPath = "~/Library/Logs/ClickShift.log"
    static let header = "Only the latest \(maxLines) lines are kept. Log file: \(displayPath)"

    private var lines: [String]

    init() {
        let existing = (try? String(contentsOf: Self.url, encoding: .utf8)) ?? ""
        lines = existing.split(separator: "\n").map(String.init).filter { $0 != Self.header }.suffix(Self.maxLines)
        write("---- ClickShift started ----")
    }

    func write(_ line: String) {
        let ts = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withInternetDateTime])
        lines.append("\(ts) \(line)")
        if lines.count > Self.maxLines { lines.removeFirst(lines.count - Self.maxLines) }
        let text = ([Self.header] + lines).joined(separator: "\n") + "\n"
        try? text.write(to: Self.url, atomically: true, encoding: .utf8)
    }
}
