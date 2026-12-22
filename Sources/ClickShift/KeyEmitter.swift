import ApplicationServices
import AppKit
import Carbon.HIToolbox

/// A key the user can assign to an action.
struct KeyChoice: Hashable, Identifiable {
    let name: String
    let code: CGKeyCode
    var id: CGKeyCode { code }

    static let all: [KeyChoice] = {
        let letters: [(String, Int)] = [
            ("A", kVK_ANSI_A), ("B", kVK_ANSI_B), ("C", kVK_ANSI_C), ("D", kVK_ANSI_D), ("E", kVK_ANSI_E),
            ("F", kVK_ANSI_F), ("G", kVK_ANSI_G), ("H", kVK_ANSI_H), ("I", kVK_ANSI_I), ("J", kVK_ANSI_J),
            ("K", kVK_ANSI_K), ("L", kVK_ANSI_L), ("M", kVK_ANSI_M), ("N", kVK_ANSI_N), ("O", kVK_ANSI_O),
            ("P", kVK_ANSI_P), ("Q", kVK_ANSI_Q), ("R", kVK_ANSI_R), ("S", kVK_ANSI_S), ("T", kVK_ANSI_T),
            ("U", kVK_ANSI_U), ("V", kVK_ANSI_V), ("W", kVK_ANSI_W), ("X", kVK_ANSI_X), ("Y", kVK_ANSI_Y),
            ("Z", kVK_ANSI_Z),
            ("←", kVK_LeftArrow), ("→", kVK_RightArrow), ("↑", kVK_UpArrow), ("↓", kVK_DownArrow),
            ("0", kVK_ANSI_0), ("1", kVK_ANSI_1), ("2", kVK_ANSI_2), ("3", kVK_ANSI_3), ("4", kVK_ANSI_4),
            ("5", kVK_ANSI_5), ("6", kVK_ANSI_6), ("7", kVK_ANSI_7), ("8", kVK_ANSI_8), ("9", kVK_ANSI_9),
            ("Space", kVK_Space), ("Return", kVK_Return), ("Tab", kVK_Tab), ("Esc", kVK_Escape),
            ("-", kVK_ANSI_Minus), ("=", kVK_ANSI_Equal), ("[", kVK_ANSI_LeftBracket), ("]", kVK_ANSI_RightBracket),
            ("Page Up", kVK_PageUp), ("Page Down", kVK_PageDown),
        ]
        return [none] + letters.map { KeyChoice(name: $0.0, code: CGKeyCode($0.1)) }
    }()

    static let none = KeyChoice(name: "—", code: CGKeyCode.max)
    var isNone: Bool { self == .none }

    static func named(_ n: String) -> KeyChoice { all.first { $0.name == n } ?? .none }
}

/// A modifier key that can be held alone (e.g. push-to-talk) or combined with a key.
/// Left and right variants are separate, because some apps listen for one side only.
enum Modifier: String, CaseIterable, Identifiable, Codable {
    case command, rightCommand, option, rightOption, control, rightControl, shift, rightShift, fn
    var id: String { rawValue }

    var code: CGKeyCode {
        switch self {
        case .command: CGKeyCode(kVK_Command)
        case .rightCommand: CGKeyCode(kVK_RightCommand)
        case .option: CGKeyCode(kVK_Option)
        case .rightOption: CGKeyCode(kVK_RightOption)
        case .control: CGKeyCode(kVK_Control)
        case .rightControl: CGKeyCode(kVK_RightControl)
        case .shift: CGKeyCode(kVK_Shift)
        case .rightShift: CGKeyCode(kVK_RightShift)
        case .fn: CGKeyCode(kVK_Function)
        }
    }

    /// Right-side modifiers get an "R" so the button cell shows which side is bound.
    var symbol: String {
        switch self {
        case .command: "⌘"
        case .rightCommand: "R⌘"
        case .option: "⌥"
        case .rightOption: "R⌥"
        case .control: "⌃"
        case .rightControl: "R⌃"
        case .shift: "⇧"
        case .rightShift: "R⇧"
        case .fn: "fn"
        }
    }

    var title: String {
        switch self {
        case .command: "⌘ Command"
        case .rightCommand: "⌘ Right Command"
        case .option: "⌥ Option"
        case .rightOption: "⌥ Right Option"
        case .control: "⌃ Control"
        case .rightControl: "⌃ Right Control"
        case .shift: "⇧ Shift"
        case .rightShift: "⇧ Right Shift"
        case .fn: "fn Function"
        }
    }

    /// Device-independent flag plus the side-specific bit (IOKit NX_DEVICE*KEYMASK) a real keyboard sets.
    var flags: CGEventFlags {
        switch self {
        case .command: [.maskCommand, CGEventFlags(rawValue: 0x08)]
        case .rightCommand: [.maskCommand, CGEventFlags(rawValue: 0x10)]
        case .option: [.maskAlternate, CGEventFlags(rawValue: 0x20)]
        case .rightOption: [.maskAlternate, CGEventFlags(rawValue: 0x40)]
        case .control: [.maskControl, CGEventFlags(rawValue: 0x01)]
        case .rightControl: [.maskControl, CGEventFlags(rawValue: 0x2000)]
        case .shift: [.maskShift, CGEventFlags(rawValue: 0x02)]
        case .rightShift: [.maskShift, CGEventFlags(rawValue: 0x04)]
        case .fn: .maskSecondaryFn
        }
    }

    /// Fixed display/press order: ⌃ ⌥ ⇧ ⌘ fn, like macOS menus.
    static let displayOrder: [Modifier] = [.control, .rightControl, .option, .rightOption, .shift, .rightShift, .command, .rightCommand, .fn]

    static func flags(_ mods: some Sequence<Modifier>) -> CGEventFlags {
        mods.reduce(into: CGEventFlags()) { $0.formUnion($1.flags) }
    }
}

/// Posts synthetic key events. Requires Accessibility permission.
enum KeyEmitter {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func requestTrust() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private static let source = CGEventSource(stateID: .hidSystemState)
    /// Never posted from, so its events carry a key's built-in flags and no modifier that is, or just was, held.
    private static let cleanSource = CGEventSource(stateID: .privateState)

    /// How many held bindings currently use each modifier; two buttons sharing ⌘ keep it down until both let go.
    private static var held: [Modifier: Int] = [:]
    private static var heldFlags: CGEventFlags { Modifier.flags(held.keys) }

    /// Flags for a binding's key event: the ones macOS gives the key itself (arrows have numeric pad + fn,
    /// Page Up/Down have fn) plus the binding's own modifiers. Modifiers held by other buttons are left out,
    /// so shifting with K still sends a plain K while another button holds ⌘ for push-to-talk.
    static func keyFlags(for b: KeyBinding) -> CGEventFlags {
        let builtIn = CGEvent(keyboardEventSource: cleanSource, virtualKey: b.key.code, keyDown: true)?.flags ?? []
        return [builtIn, .maskNonCoalesced, Modifier.flags(b.modifiers)]
    }

    /// Posts a binding's regular key, if it has one.
    /// `autorepeat` marks repeated key-downs the way a held physical key does.
    static func postKey(of b: KeyBinding, down: Bool, autorepeat: Bool = false) {
        guard !b.key.isNone,
              let e = CGEvent(keyboardEventSource: source, virtualKey: b.key.code, keyDown: down) else { return }
        if autorepeat { e.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        e.flags = keyFlags(for: b)
        e.post(tap: .cghidEventTap)
    }

    /// Presses or releases a modifier as a flags-changed event, like a real modifier key.
    static func post(_ m: Modifier, down: Bool) {
        let count = held[m, default: 0]
        if down {
            held[m] = count + 1
            guard count == 0 else { return }
        } else {
            guard count > 0 else { return }
            held[m] = count == 1 ? nil : count - 1
            guard count == 1 else { return }
        }
        guard let e = CGEvent(keyboardEventSource: source, virtualKey: m.code, keyDown: down) else { return }
        e.type = .flagsChanged
        e.flags = heldFlags
        e.post(tap: .cghidEventTap)
    }

    /// Presses a whole binding: modifiers first, then the key.
    static func press(_ b: KeyBinding) {
        for m in b.orderedModifiers { post(m, down: true) }
        postKey(of: b, down: true)
    }

    /// Releases a binding in reverse order: key first, then modifiers.
    static func release(_ b: KeyBinding) {
        postKey(of: b, down: false)
        for m in b.orderedModifiers.reversed() { post(m, down: false) }
    }
}
