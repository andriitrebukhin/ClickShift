import Foundation
import Network

/// Where button presses go.
enum OutputMode: String, CaseIterable, Identifiable {
    case keyboard, network
    var id: String { rawValue }
    var title: String { self == .keyboard ? "Keyboard" : "Network" }
}

/// OpenBikeControl protocol, network (mDNS + TCP) transport.
/// https://github.com/OpenBikeControl/openbikecontrol-protocol
enum OBC {
    static let serviceType = "_openbikecontrol._tcp"
    static let serviceUUID = "d273f680-d548-419d-b9d1-fa0472345229"

    /// Standard button IDs.
    enum Action: UInt8 {
        case shiftUp = 0x01, shiftDown = 0x02
        case up = 0x10, down = 0x11
        case select = 0x14, back = 0x15, menu = 0x16
        case steerLeft = 0x18, steerRight = 0x19
        case cameraView = 0x40

        var title: String {
            switch self {
            case .shiftUp: "Shift up"; case .shiftDown: "Shift down"
            case .up: "Up"; case .down: "Down"
            case .select: "Select"; case .back: "Back"; case .menu: "Menu"
            case .steerLeft: "Steer left"; case .steerRight: "Steer right"
            case .cameraView: "Camera"
            }
        }
    }

    /// Button State: `[0x01, id, state, id, state, …]`, state 1 = pressed, 0 = released. Empty if nothing changed.
    static func buttonState(_ changes: [(id: UInt8, pressed: Bool)]) -> [UInt8] {
        changes.isEmpty ? [] : [0x01] + changes.flatMap { [$0.id, $0.pressed ? 0x01 : 0x00] }
    }

    /// Device Status: `[0x02, battery 0–100 or 0xFF if unknown, connected]`.
    static func deviceStatus(battery: Int?, connected: Bool) -> [UInt8] {
        [0x02, battery.map { UInt8(clamping: min(max($0, 0), 100)) } ?? 0xFF, connected ? 0x01 : 0x00]
    }

    /// App Information: `[0x04, version, idLen, id…, versionLen, version…, buttonCount, buttons…]`.
    static func appInfo(_ b: [UInt8]) -> (id: String, version: String)? {
        guard b.count >= 4, b[0] == 0x04 else { return nil }
        var i = 2
        func string() -> String? {
            guard i < b.count, i + 1 + Int(b[i]) <= b.count else { return nil }
            defer { i += 1 + Int(b[i]) }
            return String(bytes: b[(i + 1)..<(i + 1 + Int(b[i]))], encoding: .utf8)
        }
        guard let id = string(), let version = string() else { return nil }
        return (id, version)
    }
}

extension ControllerButton {
    /// What each button does in a trainer app over OpenBikeControl.
    var obcAction: OBC.Action {
        switch self {
        case .plus: .shiftUp
        case .minus: .shiftDown
        case .navUp: .up
        case .navDown: .down
        case .navLeft: .steerLeft
        case .navRight: .steerRight
        case .a: .select
        case .b: .back
        case .y: .cameraView
        case .z: .menu
        }
    }
}

/// Advertises ClickShift on the local network as an OpenBikeControl device and sends button
/// states to every trainer app that connects (MyWhoosh and others). Main queue only.
final class OpenBikeControlServer {
    var onLog: ((String) -> Void)?
    var onClientsChange: ((Int) -> Void)?

    private var listener: NWListener?
    private var clients: [NWConnection] = []
    private var statusTimer: Timer?
    private var status = OBC.deviceStatus(battery: nil, connected: false)

    /// Stable per-install ID for the TXT record.
    private static var deviceID: String {
        let key = "obcDeviceID"
        if let id = UserDefaults.standard.string(forKey: key) { return id }
        let id = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12))
        UserDefaults.standard.set(id, forKey: key)
        return id
    }

    func start() {
        guard listener == nil else { return }
        do {
            let l = try NWListener(using: .tcp) // any free port; apps find it through Bonjour
            l.service = NWListener.Service(name: "ClickShift", type: OBC.serviceType, txtRecord: NWTXTRecord([
                "version": "1",
                "id": Self.deviceID,
                "name": "ClickShift",
                "service-uuids": OBC.serviceUUID,
                "manufacturer": "ClickShift",
                "model": "Zwift Click bridge",
            ]))
            l.stateUpdateHandler = { [weak self, weak l] state in
                switch state {
                case .ready:
                    self?.onLog?("Network: advertising ClickShift on port \(l?.port?.rawValue ?? 0) – pick it in the trainer app")
                case let .waiting(error):
                    self?.onLog?("Network: waiting (\(error.localizedDescription)) – allow Local Network access in System Settings")
                case let .failed(error):
                    self?.onLog?("Network: failed (\(error.localizedDescription))")
                    self?.stop()
                default: break
                }
            }
            l.newConnectionHandler = { [weak self] in self?.accept($0) }
            l.start(queue: .main)
            listener = l
            // The spec asks for a status every 30–60 s; apps may drop silent devices.
            statusTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.send(self.status)
            }
        } catch {
            onLog?("Network: could not start (\(error.localizedDescription))")
        }
    }

    func stop() {
        statusTimer?.invalidate()
        statusTimer = nil
        listener?.cancel()
        listener = nil
        let open = clients
        clients = []
        open.forEach { $0.cancel() }
        onClientsChange?(0)
    }

    func setStatus(battery: Int?, connected: Bool) {
        let new = OBC.deviceStatus(battery: battery, connected: connected)
        guard new != status else { return }
        status = new
        send(new)
    }

    func send(_ bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }
        for c in clients where c.state == .ready {
            c.send(content: Data(bytes), completion: .contentProcessed { _ in })
        }
    }

    private func accept(_ c: NWConnection) {
        clients.append(c)
        c.stateUpdateHandler = { [weak self, weak c] state in
            guard let self, let c else { return }
            switch state {
            case .ready:
                self.onLog?("Network: app connected from \(c.endpoint)")
                self.onClientsChange?(self.clients.filter { $0.state == .ready }.count)
                c.send(content: Data(self.status), completion: .contentProcessed { _ in })
            case .failed, .cancelled:
                self.drop(c)
            default: break
            }
        }
        receive(on: c)
        c.start(queue: .main)
    }

    private func receive(on c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self, weak c] data, _, done, error in
            guard let self, let c else { return }
            // Only App Information is of interest; haptic requests have nowhere to go.
            if let data, let app = OBC.appInfo([UInt8](data)) {
                self.onLog?("Network: app is \(app.id) \(app.version)")
            }
            if done || error != nil { c.cancel(); self.drop(c) } else { self.receive(on: c) }
        }
    }

    private func drop(_ c: NWConnection) {
        guard let i = clients.firstIndex(where: { $0 === c }) else { return }
        clients.remove(at: i)
        onLog?("Network: app disconnected")
        onClientsChange?(clients.filter { $0.state == .ready }.count)
    }
}
