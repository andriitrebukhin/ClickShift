import SwiftUI

@main
struct ClickShiftApp: App {
    @StateObject private var manager = ControllerManager()
    private let updates = UpdateChecker()

    init() { updates.start() } // at launch, not when the menu is first opened

    var body: some Scene {
        MenuBarExtra {
            ContentView(manager: manager, updates: updates)
        } label: {
            Image(systemName: manager.controllers.contains { $0.state == .ready } ? "bicycle.circle.fill" : "bicycle.circle")
        }
        .menuBarExtraStyle(.window)
    }
}

struct ContentView: View {
    @ObservedObject var manager: ControllerManager
    let updates: UpdateChecker

    private var shownKind: ControllerKind { manager.controllers.first?.kind ?? manager.lastKind }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("ClickShift").font(.headline)
                Spacer()
                Toggle("Enabled", isOn: $manager.enabled).toggleStyle(.switch).controlSize(.small)
            }

            UpdateBanner(updates: updates)

            GroupBox("Output") {
                VStack(alignment: .leading, spacing: 4) {
                    Picker("", selection: $manager.output) {
                        ForEach(OutputMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    if manager.output == .network {
                        HStack(spacing: 4) {
                            Image(systemName: manager.networkClients > 0 ? "checkmark.circle.fill" : "ellipsis.circle")
                                .foregroundStyle(manager.networkClients > 0 ? .green : .secondary)
                            Text(manager.networkClients > 0
                                 ? "Trainer app connected"
                                 : "Waiting – pick ClickShift as a controller in MyWhoosh")
                        }
                        .font(.caption)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Click v1 has no buttons that press keys in Network mode.
            if !manager.accessibilityGranted, manager.output == .keyboard || shownKind == .clickV2 {
                GroupBox {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(manager.output == .keyboard
                             ? "Accessibility permission is needed to send key presses to other apps."
                             : "Accessibility permission is needed for the buttons that press keys. Shifting and steering work without it.")
                            .font(.callout)
                        HStack {
                            Button("Grant…") { KeyEmitter.requestTrust() }
                            Button("Open Settings") { KeyEmitter.openAccessibilitySettings() }
                            Button("Re-check") { manager.accessibilityGranted = KeyEmitter.isTrusted }
                        }
                    }
                }
            }

            GroupBox("Controllers") {
                VStack(alignment: .leading, spacing: 4) {
                    Text(manager.bluetoothStatus).font(.caption).foregroundStyle(.secondary)
                    if manager.controllers.isEmpty {
                        Text(manager.isScanning ? "Searching… wake the Click by pressing a button." : "No controller connected.")
                            .font(.callout)
                    }
                    ForEach(manager.controllers) { c in
                        HStack {
                            Image(systemName: c.state == .ready ? "checkmark.circle.fill" : "ellipsis.circle")
                                .foregroundStyle(c.state == .ready ? .green : .secondary)
                            Text(c.kind.rawValue)
                            if c.state != .ready { Text(c.state.rawValue).foregroundStyle(.secondary) }
                            Spacer()
                            if let b = c.battery { Text("\(b)%").monospacedDigit().foregroundStyle(.secondary) }
                        }
                    }
                    HStack {
                        Button(manager.isScanning ? "Stop scan" : "Scan") {
                            manager.isScanning ? manager.stopScan() : manager.startScan()
                        }
                        Button("Disconnect all") { manager.disconnectAll() }
                            .disabled(manager.controllers.isEmpty)
                    }
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(ButtonSection.sections(for: shownKind)) { section in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(section.title).font(.caption).foregroundStyle(.secondary)
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())],
                                      alignment: .leading, spacing: 4) {
                                ForEach(section.buttons) { ButtonCell(manager: manager, button: $0) }
                            }
                        }
                    }
                    if manager.output == .keyboard || shownKind == .clickV2 {
                        HStack {
                            Spacer()
                            Button("Reset to defaults") { manager.resetMappings() }.controlSize(.small)
                        }
                    }
                }
            } label: {
                Text("Buttons – \(shownKind.rawValue)")
            }

            GroupBox("Log") {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(manager.log.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.caption.monospaced()).textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 90)
            }

            UpdateSettings(updates: updates)

            HStack {
                Text(manager.output == .keyboard
                     ? "Key presses go to the app in focus."
                     : shownKind == .clickV2
                     ? "Shifting and steering use the network. Keys go to the app in focus."
                     : "Sent over the local network (OpenBikeControl).").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
        }
        .padding()
        .frame(width: 380)
        .onAppear { manager.accessibilityGranted = KeyEmitter.isTrusted }
    }
}

struct ButtonSection: Identifiable {
    let title: String
    let buttons: [ControllerButton]
    var id: String { title }

    static func sections(for kind: ControllerKind) -> [ButtonSection] {
        let shift = ButtonSection(title: "Shift", buttons: [.plus, .minus])
        guard kind == .clickV2 else { return [shift] }
        return [
            shift,
            ButtonSection(title: "D-pad", buttons: [.navUp, .navDown, .navLeft, .navRight]),
            ButtonSection(title: "Buttons", buttons: [.a, .b, .y, .z]),
        ]
    }
}

/// Compact "label  [mods ▾] [key ▾]" cell; highlighted while the physical button is held.
struct ButtonCell: View {
    @ObservedObject var manager: ControllerManager
    let button: ControllerButton

    var body: some View {
        let isPressed = manager.pressedButtons.contains(button)
        let binding = manager.binding(for: button)
        HStack(spacing: 4) {
            Text(button.shortTitle)
                .fontWeight(isPressed ? .bold : .regular)
                .foregroundStyle(isPressed ? Color.accentColor : .primary)
                .frame(width: 40, alignment: .leading)
            if manager.output == .network, let action = button.obcAction {
                // Fixed by the protocol: the trainer app decides what each action does.
                Text(action.title)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Menu {
                    ForEach(Modifier.displayOrder) { m in
                        Toggle(m.title, isOn: Binding(
                            get: { binding.modifiers.contains(m) },
                            set: { on in
                                var b = manager.binding(for: button)
                                if on { b.modifiers.insert(m) } else { b.modifiers.remove(m) }
                                manager.setBinding(b, for: button)
                            }
                        ))
                    }
                    Divider()
                    Button("No modifiers") {
                        var b = manager.binding(for: button)
                        b.modifiers = []
                        manager.setBinding(b, for: button)
                    }
                    .disabled(binding.modifiers.isEmpty)
                } label: {
                    Text(binding.modifiers.isEmpty ? "mod" : binding.modifierSymbols)
                        .foregroundStyle(binding.modifiers.isEmpty ? .secondary : .primary)
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Modifiers held while this button is held. Pick none for the key to make it a hold-only button (e.g. push-to-talk).")
                Picker("", selection: Binding(
                    get: { binding.key },
                    set: {
                        var b = manager.binding(for: button)
                        b.key = $0
                        manager.setBinding(b, for: button)
                    }
                )) {
                    ForEach(KeyChoice.all) { Text($0.name).tag($0) }
                }
                .labelsHidden()
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 5).fill(isPressed ? Color.accentColor.opacity(0.15) : .clear))
    }
}
