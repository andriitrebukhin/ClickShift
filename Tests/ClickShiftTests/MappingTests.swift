import CoreGraphics
import Foundation
import Testing
@testable import ClickShift

@Suite struct DefaultBindings {
    @Test func myWhooshLayout() {
        #expect(ControllerButton.plus.defaultKey.name == "K")
        #expect(ControllerButton.minus.defaultKey.name == "I")
        #expect(ControllerButton.navUp.defaultKey.name == "↑")
        #expect(ControllerButton.navDown.defaultKey.name == "↓")
        #expect(ControllerButton.navLeft.defaultKey.name == "←")
        #expect(ControllerButton.navRight.defaultKey.name == "→")
        #expect(ControllerButton.a.defaultKey.name == "1")
        #expect(ControllerButton.b.defaultKey.name == "U")
        #expect(ControllerButton.y.defaultKey.name == "2")
        #expect(ControllerButton.z.defaultKey.name == "3")
    }

    @Test(arguments: ControllerButton.allCases)
    func everyButtonHasAKey(button: ControllerButton) {
        #expect(!button.defaultKey.isNone)
    }

    @Test func keyNamesAreUnique() {
        let names = KeyChoice.all.map(\.name)
        #expect(Set(names).count == names.count)
    }

    @Test func unknownKeyNameFallsBackToNone() {
        #expect(KeyChoice.named("no such key").isNone)
    }

    @Test func buttonsShownPerController() {
        #expect(ControllerButton.buttons(for: .clickV1) == [.plus, .minus])
        #expect(ControllerButton.buttons(for: .clickV2).count == 10)
    }
}

/// Uses an isolated UserDefaults suite, so it never touches the real app settings.
@Suite(.serialized) struct SavedBindings {
    let suiteName = "ClickShiftTests.\(UUID().uuidString)"

    func withIsolatedDefaults(_ body: () -> Void) {
        let original = MappingStore.defaults
        let isolated = UserDefaults(suiteName: suiteName)!
        MappingStore.defaults = isolated
        defer {
            MappingStore.defaults = original
            isolated.removePersistentDomain(forName: suiteName)
        }
        body()
    }

    @Test func savedKeyOverridesDefault() {
        withIsolatedDefaults {
            MappingStore.set(KeyBinding(key: .named("Space")), for: .a)
            #expect(MappingStore.get(.a).name == "Space")
            #expect(MappingStore.get(.b) == KeyBinding(key: ControllerButton.b.defaultKey))
        }
    }

    @Test func resetRestoresDefaults() {
        withIsolatedDefaults {
            MappingStore.set(KeyBinding(modifiers: [.command], key: .named("Space")), for: .plus)
            MappingStore.set(KeyBinding(), for: .minus)
            MappingStore.reset()
            for button in ControllerButton.allCases {
                #expect(MappingStore.get(button) == KeyBinding(key: button.defaultKey))
            }
        }
    }

    @Test func modifierOnlyBindingIsSaved() {
        withIsolatedDefaults {
            MappingStore.set(KeyBinding(modifiers: [.rightCommand]), for: .y)
            let saved = MappingStore.get(.y)
            #expect(saved.modifiers == [.rightCommand])
            #expect(saved.key.isNone)
            #expect(!saved.isNone)
            #expect(saved.name == "R⌘")
        }
    }

    @Test func comboBindingIsSaved() {
        withIsolatedDefaults {
            MappingStore.set(KeyBinding(modifiers: [.command, .shift], key: .named("K")), for: .a)
            #expect(MappingStore.get(.a).name == "⇧⌘K")
        }
    }

    @Test func oldSettingsWithoutModifiersStillLoad() {
        withIsolatedDefaults {
            MappingStore.defaults.set("Space", forKey: "btn.a.key")
            #expect(MappingStore.get(.a) == KeyBinding(key: .named("Space")))
        }
    }
}

@Suite struct ModifierFlags {
    @Test func sidesSetDistinctDeviceBits() {
        let left = Modifier.command.flags, right = Modifier.rightCommand.flags
        #expect(left.contains(.maskCommand) && right.contains(.maskCommand))
        #expect(left != right)
    }

    @Test func combinedFlags() {
        let f = Modifier.flags([.control, .option, .shift, .command, .fn])
        for mask: CGEventFlags in [.maskControl, .maskAlternate, .maskShift, .maskCommand, .maskSecondaryFn] {
            #expect(f.contains(mask))
        }
    }

    @Test func arrowAndPageKeysKeepTheirBuiltInFlags() {
        for name in ["←", "→", "↑", "↓"] {
            let f = KeyEmitter.keyFlags(for: KeyBinding(key: .named(name)))
            #expect(f.contains([.maskNumericPad, .maskSecondaryFn]))
        }
        for name in ["Page Up", "Page Down"] {
            #expect(KeyEmitter.keyFlags(for: KeyBinding(key: .named(name))).contains(.maskSecondaryFn))
        }
        let combo = KeyEmitter.keyFlags(for: KeyBinding(modifiers: [.command], key: .named("←")))
        #expect(combo.contains([.maskNumericPad, .maskSecondaryFn, .maskCommand]))
    }

    @Test func keyCarriesOnlyItsOwnModifiers() {
        let all = Modifier.flags(Modifier.allCases)
        #expect(KeyEmitter.keyFlags(for: KeyBinding(key: .named("K"))).isDisjoint(with: all))
        let combo = KeyEmitter.keyFlags(for: KeyBinding(modifiers: [.command, .shift], key: .named("K")))
        #expect(combo.intersection(all) == Modifier.flags([.command, .shift]))
    }

    @Test func modifierCodesAreUnique() {
        #expect(Set(Modifier.allCases.map(\.code)).count == Modifier.allCases.count)
    }
}
