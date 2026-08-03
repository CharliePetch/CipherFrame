import Foundation
import Observation

/// Station-side state for the Settings pane: capacity numbers from /storage and
/// endpoint recovery over IPNS.
///
/// The station's own identity (uid, post counts, peer id) deliberately isn't
/// duplicated here — it lives in `AppEnvironment.myProfile`, which the whole app
/// already shares. Refreshing through the environment means an endpoint that
/// moves during a Settings visit is picked up by the feed and profile too,
/// rather than only by this screen.
@MainActor
@Observable
final class SettingsViewModel {
    var storage: StorageInfo?
    var isBusy = false
    var error: String?

    private let env: AppEnvironment
    init(env: AppEnvironment) { self.env = env }

    var profile: StationProfile? { env.myProfile }
    var credentials: DeviceCredentials? { env.credentialStore.credentials }

    /// Posts this app authored, as counted by the station's manifest.
    var ownClientPostCount: Int? { profile?.manifestPostsByClient?[Constants.clientName] }

    func load() async {
        error = nil
        await env.refreshOwnProfile()

        // `refreshOwnProfile` logs and swallows — right for the feed, where a
        // transient failure should not shove an error in front of cached posts,
        // but wrong here: Settings is exactly where "we can't reach your station"
        // is the actionable answer, and the alternative is rows that silently
        // render blank as though the station had nothing to report. We can only
        // observe the outcome, since the shared helper reports no error.
        if profile == nil {
            error = "Couldn't reach your station just now, so the numbers below may be missing or out of date."
        }

        await loadStorage()
    }

    /// Capacity is best-effort: a station running an older build has no /storage
    /// route, and a Settings pane without a usage bar is better than an error.
    func loadStorage() async {
        guard let endpoint = credentials?.stationEndpoint else { return }
        do {
            storage = try await env.api.fetchStorage(stationURL: endpoint)
        } catch {
            print("[CipherFrame] Failed to load storage info: \(error.localizedDescription)")
        }
    }

    /// Re-discover the station's endpoint from its published record, for when the
    /// tunnel URL changed (Pi rebooted, new quick-tunnel).
    ///
    /// Resolves the base36 `ipns_name` (k51…) — that is what gateways and the
    /// delegated-routing API answer for. The base58 peer id names the same key
    /// but is not a resolvable IPNS name.
    func refreshEndpointViaIPNS() async {
        // Clear first: leaving a previous failure on screen while a new attempt
        // is in flight makes a fresh error indistinguishable from a stale one.
        error = nil

        guard let creds = credentials, let name = creds.ipnsRecoveryName, !name.isEmpty else {
            error = "No IPNS name stored for this station — re-pair to enable recovery."
            return
        }
        // Named, not "the active station": the switcher sits in this screen's
        // toolbar, so the user can be acting as someone else by the time a
        // resolve comes back.
        let stationUid = creds.stationUid

        isBusy = true
        defer { isBusy = false }

        do {
            let published = try await env.gateway.resolveIPNS(peerId: name, as: StationProfile.self)
            try env.credentialStore.updateEndpoint(published.endpoint, forStationUid: stationUid)
            await load()
        } catch {
            self.error = "IPNS lookup failed: \(error.localizedDescription)"
        }
    }

    // MARK: - Presentation helpers

    private static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    func formatBytes(_ bytes: Int) -> String {
        Self.byteFormatter.string(fromByteCount: Int64(bytes))
    }

    /// The /storage breakdown is keyed by protocol client name — the same bucket
    /// keys the manifest uses. Show the product each one belongs to instead.
    func clientDisplayName(_ key: String) -> String {
        switch key {
        case Constants.clientName: return "CipherFrame"
        case "drive": return "CipherVault"
        default: return key.capitalized
        }
    }

    func clientIcon(_ key: String) -> String {
        switch key {
        case Constants.clientName: return "photo.stack"
        case "drive": return "folder.fill"
        default: return "app.fill"
        }
    }
}
