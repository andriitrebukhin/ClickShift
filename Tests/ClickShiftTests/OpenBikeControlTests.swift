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

    @Test func shiftButtonsMapToShiftActions() {
        #expect(ControllerButton.plus.obcAction == .shiftUp)
        #expect(ControllerButton.minus.obcAction == .shiftDown)
        #expect(Set(ControllerButton.allCases.map(\.obcAction)).count == ControllerButton.allCases.count)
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
