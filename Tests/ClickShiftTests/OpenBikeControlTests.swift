import Foundation
import Testing
@testable import ClickShift

@Suite struct OpenBikeControlTests {
    @Test func buttonStateListsEachChange() {
        #expect(OBC.buttonState([(0x01, true)]) == [0x01, 0x01, 0x01])
        #expect(OBC.buttonState([(0x01, false), (0x02, true)]) == [0x01, 0x01, 0x00, 0x02, 0x01])
        #expect(OBC.buttonState([]).isEmpty)
    }

    @Test func deviceStatusCarriesBatteryAndReadiness() {
        #expect(OBC.deviceStatus(battery: 85, connected: true) == [0x02, 0x55, 0x01])
        #expect(OBC.deviceStatus(battery: nil, connected: false) == [0x02, 0xFF, 0x00])
        #expect(OBC.deviceStatus(battery: 250, connected: true) == [0x02, 100, 0x01])
    }

    @Test func appInfoIsParsed() {
        let bytes: [UInt8] = [0x04, 0x01, 0x05] + Array("zwift".utf8) + [0x06] + Array("1.52.0".utf8) + [0x02, 0x01, 0x02]
        let app = OBC.appInfo(bytes)
        #expect(app?.id == "zwift")
        #expect(app?.version == "1.52.0")
        #expect(OBC.appInfo([0x04, 0x01, 0x09, 0x61]) == nil) // truncated
        #expect(OBC.appInfo([0x03, 0x01, 0x00, 0x00]) == nil) // haptic, not app info
    }

    @Test func onlyShiftingAndSteeringUseTheNetwork() {
        let actions: [ControllerButton: OBC.Action] = [
            .plus: .shiftUp, .minus: .shiftDown, .navLeft: .steerLeft, .navRight: .steerRight,
        ]
        for button in ControllerButton.allCases { #expect(button.obcAction == actions[button]) }
    }

    @Test func buttonsWithoutNetworkActionAreLeftOut() {
        #expect(OBC.buttonState(released: [.plus, .a], pressed: [.navLeft, .z]) == [0x01, 0x01, 0x00, 0x18, 0x01])
        #expect(OBC.buttonState(released: [.b], pressed: [.navUp]).isEmpty)
    }
}

@Suite struct OutputModeTests {
    private func withDefaults(_ run: (UserDefaults) -> Void) throws {
        let suite = "ClickShiftTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        run(defaults)
    }

    @Test func newInstallUsesNetworkAndKeepsIt() throws {
        try withDefaults { defaults in
            #expect(OutputMode.load(from: defaults) == .network)
            defaults.set("Zwift Click v2", forKey: "lastKind") // a controller was found later
            #expect(OutputMode.load(from: defaults) == .network)
        }
    }

    @Test func updatingFromKeyboardOnlyVersionKeepsKeyboard() throws {
        try withDefaults { defaults in
            defaults.set("Zwift Click", forKey: "lastKind")
            #expect(OutputMode.load(from: defaults) == .keyboard)
        }
    }

    @Test(arguments: OutputMode.allCases) func savedChoiceWins(mode: OutputMode) throws {
        try withDefaults { defaults in
            defaults.set("Zwift Click", forKey: "lastKind")
            defaults.set(mode.rawValue, forKey: "output")
            #expect(OutputMode.load(from: defaults) == mode)
        }
    }
}

@MainActor @Suite struct MessagePacerTests {
    @Test func burstIsSpacedOutInOrder() async throws {
        var sent: [(message: [UInt8], at: Date)] = []
        let pacer = MessagePacer { sent.append(($0, Date())) }
        let burst: [[UInt8]] = [[1, 1, 1], [1, 1, 0], [1, 2, 1], [1, 2, 0]]
        burst.forEach(pacer.send)
        #expect(sent.map(\.message) == [[1, 1, 1]]) // the first goes out without delay
        for _ in 0..<200 where sent.count < burst.count { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(sent.map(\.message) == burst)
        for (a, b) in zip(sent, sent.dropFirst()) { #expect(b.at.timeIntervalSince(a.at) >= MessagePacer.gap * 0.9) }
    }

    @Test func flushSendsTheRest() {
        var sent: [[UInt8]] = []
        let pacer = MessagePacer { sent.append($0) }
        [[1, 1, 1], [1, 1, 0]].forEach(pacer.send)
        pacer.flush()
        #expect(sent == [[1, 1, 1], [1, 1, 0]])
    }
}

@Suite struct HandshakeTests {
    @Test func clickV1SaysRideOnOnly() {
        #expect(ControllerKind.clickV1.handshake() == [Zwift.rideOn])
        #expect(ControllerKind.clickV1.keepAlive() == nil)
    }

    @Test func clickV2OpensSessionAndKeepsItAlive() {
        #expect(ControllerKind.clickV2.handshake() == [Zwift.rideOn + [0x02, 0x03], [0x00, 0x08, 0x00], [0x00, 0x08, 0x10]])
        #expect(ControllerKind.clickV2.keepAlive() == [0x00, 0x08, 0x10])
    }

    @Test func legacyClickV2HandshakeHasNoKeepAlive() {
        #expect(ControllerKind.clickV2.handshake(legacy: true) == [Zwift.rideOn, [0xFF, 0x04, 0x00]])
        #expect(ControllerKind.clickV2.keepAlive(legacy: true) == nil)
    }
}
