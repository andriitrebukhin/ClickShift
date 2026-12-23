import AppKit
import SwiftUI

/// A release version such as "0.2.0" or "v0.2.0".
struct AppVersion: Comparable, CustomStringConvertible {
    let parts: [Int]
    var description: String { parts.map(String.init).joined(separator: ".") }

    /// Exactly X.Y.Z, optionally prefixed with "v" – the format release.sh produces.
    init?(_ string: String) {
        let fields = (string.hasPrefix("v") ? String(string.dropFirst()) : string)
            .split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 3,
              fields.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
        let numbers = fields.compactMap { Int($0) }
        guard numbers.count == 3 else { return nil } // too large for Int
        parts = numbers
    }

    static func < (a: AppVersion, b: AppVersion) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
}

/// Asks GitHub once a day whether a newer release exists. It only tells the user: nothing is downloaded or installed.
@MainActor
final class UpdateChecker: ObservableObject {
    enum Status: Equatable { case idle, checking, upToDate, failed }

    @Published private(set) var status = Status.idle
    /// Set when a release newer than this app is known.
    @Published private(set) var available: AppVersion?
    @Published var automatic: Bool {
        didSet {
            defaults.set(automatic, forKey: "checkForUpdates")
            if automatic { Task { await checkIfDue() } }
        }
    }

    let current: AppVersion?

    static let releasesPage = URL(string: "https://github.com/andriitrebukhin/ClickShift/releases/latest")!
    nonisolated private static let api = URL(string: "https://api.github.com/repos/andriitrebukhin/ClickShift/releases/latest")!
    private static let interval: TimeInterval = 24 * 60 * 60

    private let defaults: UserDefaults
    private let fetch: () async throws -> Data
    private var timer: Timer?

    init(current: String? = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
         defaults: UserDefaults = .standard,
         fetch: @escaping () async throws -> Data = UpdateChecker.fetchLatest) {
        self.current = current.flatMap(AppVersion.init)
        self.defaults = defaults
        self.fetch = fetch
        automatic = defaults.object(forKey: "checkForUpdates") as? Bool ?? true
        // Remembered, so the notice survives a restart between daily checks.
        note(defaults.string(forKey: "latestRelease").flatMap(AppVersion.init))
    }

    /// Checks now if a check is due, then keeps looking hourly; failed checks are retried that way too.
    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.checkIfDue() }
        }
        Task { await checkIfDue() }
    }

    func checkIfDue(now: Date = Date()) async {
        guard automatic else { return }
        if let last = defaults.object(forKey: "lastUpdateCheck") as? Date,
           (0..<Self.interval).contains(now.timeIntervalSince(last)) { return }
        await check(now: now)
    }

    func check(now: Date = Date()) async {
        guard status != .checking else { return }
        status = .checking
        do {
            let release = try JSONDecoder().decode(Release.self, from: await fetch())
            guard let latest = AppVersion(release.tag_name) else { throw URLError(.cannotParseResponse) }
            defaults.set(now, forKey: "lastUpdateCheck")
            defaults.set(latest.description, forKey: "latestRelease")
            note(latest)
            status = .upToDate
        } catch {
            status = .failed
        }
    }

    private func note(_ latest: AppVersion?) {
        guard let latest, let current, latest > current else { available = nil; return }
        available = latest
    }

    private struct Release: Decodable { let tag_name: String }

    nonisolated private static func fetchLatest() async throws -> Data {
        var request = URLRequest(url: api, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("ClickShift", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}

// MARK: - Views

/// Shown at the top of the menu while a newer release exists.
struct UpdateBanner: View {
    @ObservedObject var updates: UpdateChecker

    var body: some View {
        if let version = updates.available {
            GroupBox {
                HStack {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.accentColor)
                    Text("ClickShift \(version.description) is available")
                    Spacer()
                    Button("Download…") { NSWorkspace.shared.open(UpdateChecker.releasesPage) }
                        .controlSize(.small)
                }
            }
        }
    }
}

struct UpdateSettings: View {
    @ObservedObject var updates: UpdateChecker

    private var statusText: String {
        switch updates.status {
        case .checking: return "Checking…"
        case .failed: return "Check failed"
        case .upToDate where updates.available == nil: return "Up to date"
        default: return updates.current.map { "Version \($0)" } ?? ""
        }
    }

    var body: some View {
        HStack {
            Toggle("Check for updates daily", isOn: $updates.automatic).toggleStyle(.checkbox)
            Spacer()
            Text(statusText).foregroundStyle(.secondary)
            Button("Check now") { Task { await updates.check() } }
                .disabled(updates.status == .checking)
        }
        .font(.caption)
        .controlSize(.small)
    }
}
