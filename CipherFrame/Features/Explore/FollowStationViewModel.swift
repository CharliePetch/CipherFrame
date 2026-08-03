import Foundation
import Observation

/// Turns a scanned or pasted station link into a preview of whose station it is,
/// and — only after the person says yes — into a follow request.
///
/// Nothing here contacts the scanned string. `StationQRLink` reduces it to an
/// IPNS name or rejects it, and the name is resolved through
/// `IPFSGateway.resolveIPNS`, which verifies the record's Ed25519 signature
/// against the key embedded in the name itself. The endpoint that gets talked to
/// is the one the station published in that verified record, never a host the
/// code chose.
@MainActor
@Observable
final class FollowStationViewModel {

    /// Where a link came from, so the "this isn't a station link" message can say
    /// which thing was wrong — a bad scan and a mistyped paste are different
    /// mistakes with different fixes.
    enum LinkSource {
        case scanned
        case typed
    }

    /// Everything the preview needs to answer "is this the person in front of me?".
    struct StationPreview {
        let profile: StationProfile
        let clientProfile: CipherClientProfile?
        let ipnsName: String
        /// The published endpoint answered a live /profile during this lookup.
        let isReachable: Bool
        let alreadyFollowing: Bool
        let isOwnStation: Bool

        var displayName: String {
            clientProfile?.bestName(fallbackUid: profile.uid) ?? profile.shortUid
        }

        /// Host only: the full tunnel URL is long, changes on every station
        /// restart, and the host is the part worth recognising.
        var endpointHost: String {
            URL(string: profile.endpoint)?.host() ?? profile.endpoint
        }

        var shortUid: String { profile.shortUid }
    }

    enum Phase {
        case input
        case resolving
        case preview(StationPreview)
        case sent(StationPreview)
    }

    var link = ""
    var phase: Phase = .input
    var error: String?
    var isSending = false

    private let env: AppEnvironment
    init(env: AppEnvironment) { self.env = env }

    // MARK: - Resolve

    /// Scanned codes and typed links both land here — one path, so the preview
    /// can't be skipped by whichever way the link arrived (and so the whole flow
    /// is reachable on a Simulator, which has no camera).
    func lookUp(_ raw: String, from source: LinkSource) async {
        error = nil

        guard let name = StationQRLink.ipnsName(fromScanned: raw) else {
            phase = .input
            error = source == .scanned
                ? "That QR code isn't a Cipher Station link. It read fine — it just carries something else, so there's no station to look up."
                : "That isn't a Cipher Station link. It should look like https://k51….ipns.dweb.link — the link under someone's QR code."
            return
        }

        phase = .resolving

        // Step 1 — the station's own published record. Failing here means we
        // never found the station at all.
        guard let published = await withDeadline(35, { [env] in
            try? await env.gateway.resolveIPNS(peerId: name, as: StationProfile.self)
        }) else {
            phase = .input
            error = "Couldn't find this station. Nothing resolves for the IPNS name in that link — either no station has ever published under it, or its record isn't reachable on IPFS right now."
            return
        }

        let endpoint = published.endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !endpoint.isEmpty else {
            phase = .input
            error = "Found this station's record, but it lists no address to reach it. Nothing can be sent until it publishes one."
            return
        }

        // Step 2 — is it answering? A published record long outlives the tunnel
        // URL inside it, so "found" and "reachable" are genuinely different
        // answers and the preview says which one this is.
        let live = await withDeadline(20, { [env] in
            try? await env.api.profile(stationURL: endpoint)
        })
        let profile = live ?? published

        // Step 3 — the identity a person actually recognises. Best-effort: a
        // station with no CipherFrame profile yet still previews, by uid.
        let clientProfile = await withDeadline(20, { [env] () -> CipherManifest? in
            guard let cid = profile.resolvedManifestCid else { return nil }
            return try? await env.gateway.fetchJSON(cid: cid, as: CipherManifest.self)
        })?.clientProfile()

        let following = await env.followingUids()

        phase = .preview(StationPreview(
            profile: profile,
            clientProfile: clientProfile,
            ipnsName: name,
            isReachable: live != nil,
            alreadyFollowing: following.contains(profile.uid),
            isOwnStation: profile.uid == env.myUid
        ))
    }

    // MARK: - Follow

    /// The confirm step. Uses the shared `AppEnvironment.follow`, the same call
    /// the profile screen's Follow button makes.
    func sendFollowRequest(to preview: StationPreview) async {
        guard !isSending else { return }
        isSending = true
        error = nil
        defer { isSending = false }

        do {
            try await env.follow(preview.profile)
            phase = .sent(preview)
        } catch {
            self.error = "The follow request didn't go through: \(error.localizedDescription)"
        }
    }

    func backToInput() {
        phase = .input
        error = nil
    }

    // MARK: - Deadlines

    /// Run `work`, giving up after `seconds`.
    ///
    /// The layers underneath are sized for machines, not for someone holding a
    /// phone up to a stranger's screen: the API client allows 120s because an
    /// upload can block on an IPNS publish, and a full IPNS resolve walks several
    /// routers and gateways in turn. Left alone, an unreachable station shows a
    /// spinner for minutes, which is the one outcome this flow may not have.
    private func withDeadline<T>(_ seconds: Double, _ work: @escaping @MainActor () async -> T?) async -> T? {
        let job = Task { @MainActor in await work() }
        let watchdog = Task {
            try? await Task.sleep(for: .seconds(seconds))
            job.cancel()   // URLSession throws on cancel, so the work unwinds promptly
        }
        defer { watchdog.cancel() }
        return await job.value
    }
}
