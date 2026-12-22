import Foundation

extension ControllerButton {
    /// Defaults match MyWhoosh's keyboard controls: + = K (shift up), − = I (shift down),
    /// D-pad = arrow keys, A = 1, B = U, Y = 2, Z = 3.
    var defaultKey: KeyChoice {
        switch self {
        case .plus: .named("K")
        case .minus: .named("I")
        case .navLeft: .named("←")
        case .navRight: .named("→")
        case .navUp: .named("↑")
        case .navDown: .named("↓")
        case .a: .named("1")
        case .b: .named("U")
        case .y: .named("2")
        case .z: .named("3")
        }
    }
}

/// What a button sends: optional modifiers held for as long as the button is, plus an optional key.
/// Modifiers alone act as a hold (e.g. hold Right ⌘ for push-to-talk).
struct KeyBinding: Hashable {
    var modifiers: Set<Modifier> = []
    var key: KeyChoice = .none

    var isNone: Bool { modifiers.isEmpty && key.isNone }
    var orderedModifiers: [Modifier] { Modifier.displayOrder.filter(modifiers.contains) }
    var modifierSymbols: String { orderedModifiers.map(\.symbol).joined() }
    var name: String { isNone ? "—" : modifierSymbols + (key.isNone ? "" : key.name) }
}

enum MappingStore {
    /// Where bindings are saved. Tests swap in an isolated suite.
    static var defaults = UserDefaults.standard

    private static func storageKey(_ b: ControllerButton) -> String { "btn.\(b.rawValue).key" }
    private static func modifiersKey(_ b: ControllerButton) -> String { "btn.\(b.rawValue).mods" }

    static func get(_ b: ControllerButton) -> KeyBinding {
        let key = defaults.string(forKey: storageKey(b)).map(KeyChoice.named) ?? b.defaultKey
        let mods = (defaults.stringArray(forKey: modifiersKey(b)) ?? []).compactMap(Modifier.init(rawValue:))
        return KeyBinding(modifiers: Set(mods), key: key)
    }

    static func set(_ k: KeyBinding, for b: ControllerButton) {
        defaults.set(k.key.name, forKey: storageKey(b))
        defaults.set(k.orderedModifiers.map(\.rawValue), forKey: modifiersKey(b))
    }

    static func reset() {
        for b in ControllerButton.allCases {
            defaults.removeObject(forKey: storageKey(b))
            defaults.removeObject(forKey: modifiersKey(b))
        }
    }
}
