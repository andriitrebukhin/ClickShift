import Foundation
import Testing
@testable import ClickShift

@Suite struct AppVersionTests {
    @Test func parsesReleaseTags() {
        #expect(AppVersion("v0.2.0")?.description == "0.2.0")
        #expect(AppVersion("0.2.0") == AppVersion("v0.2.0"))
        for bad in ["", "v", "1.2", "1.2.3.4", "1..3", "1.2.3-beta", "1.-2.3", "99999999999999999999.0.0"] {
            #expect(AppVersion(bad) == nil)
        }
    }

    @Test func comparesNumerically() throws {
        let old = try #require(AppVersion("0.9.0")), new = try #require(AppVersion("0.10.0"))
        #expect(old < new)
        #expect(!(new < old))
    }
}

@MainActor @Suite struct UpdateCheckerTests {
    private final class Server {
        var body = #"{"tag_name":"v0.2.0"}"#
        var offline = false
        var requests = 0
        func respond() throws -> Data {
            requests += 1
            if offline { throw URLError(.notConnectedToInternet) }
            return Data(body.utf8)
        }
    }

    private let server = Server()

    private func withDefaults(_ run: (UserDefaults) async throws -> Void) async throws {
        let suite = "ClickShiftTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try await run(defaults)
    }

    private func checker(_ current: String, _ defaults: UserDefaults) -> UpdateChecker {
        UpdateChecker(current: current, defaults: defaults) { [server] in try server.respond() }
    }

    @Test func reportsOnlyNewerReleases() async throws {
        for (current, expected) in [("0.1.1", "0.2.0"), ("0.2.0", nil), ("0.3.0", nil)] as [(String, String?)] {
            try await withDefaults { defaults in
                let updates = checker(current, defaults)
                await updates.check()
                #expect(updates.available?.description == expected)
                #expect(updates.status == .upToDate)
            }
        }
    }

    @Test func checksOnceADay() async throws {
        try await withDefaults { defaults in
            let updates = checker("0.1.1", defaults), now = Date()
            await updates.checkIfDue(now: now)
            await updates.checkIfDue(now: now + 60 * 60)
            #expect(server.requests == 1)
            await updates.checkIfDue(now: now + 25 * 60 * 60)
            #expect(server.requests == 2)
        }
    }

    @Test func turnedOffMeansNoRequests() async throws {
        try await withDefaults { defaults in
            defaults.set(false, forKey: "checkForUpdates")
            await checker("0.1.1", defaults).checkIfDue()
            #expect(server.requests == 0)
        }
    }

    @Test func failureKeepsNoticeAndIsRetried() async throws {
        try await withDefaults { defaults in
            let updates = checker("0.1.1", defaults), now = Date()
            await updates.checkIfDue(now: now)
            server.offline = true
            await updates.checkIfDue(now: now + 25 * 60 * 60)
            #expect(updates.status == .failed)
            #expect(updates.available?.description == "0.2.0")
            await updates.checkIfDue(now: now + 26 * 60 * 60)
            #expect(server.requests == 3)
            server.offline = false
            server.body = "not json"
            await updates.check()
            #expect(updates.status == .failed)
        }
    }

    @Test func noticeSurvivesRestartAndClearsAfterUpdating() async throws {
        try await withDefaults { defaults in
            await checker("0.1.1", defaults).check()
            #expect(checker("0.1.1", defaults).available?.description == "0.2.0")
            #expect(checker("0.2.0", defaults).available == nil)
        }
    }
}
