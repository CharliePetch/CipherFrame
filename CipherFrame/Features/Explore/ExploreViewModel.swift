import Foundation
import Observation

@MainActor
@Observable
final class ExploreViewModel {
    var query = ""
    var result: StationProfile?
    var resultClientProfile: CipherClientProfile?
    var searching = false
    var error: String?
    var following: [FollowingStation] = []

    private let env: AppEnvironment
    init(env: AppEnvironment) { self.env = env }

    func loadFollowing() async {
        following = (try? await env.api.listFollowing())?.following ?? []
    }

    func search() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var url = trimmed
        if !url.hasPrefix("http://") && !url.hasPrefix("https://") { url = "https://" + url }
        if url.hasSuffix("/") { url = String(url.dropLast()) }

        searching = true
        error = nil
        result = nil
        resultClientProfile = nil
        defer { searching = false }
        do {
            let profile = try await env.api.profile(stationURL: url)
            result = profile
            if let cid = profile.resolvedManifestCid,
               let manifest = try? await env.gateway.fetchJSON(cid: cid, as: CipherManifest.self) {
                resultClientProfile = manifest.clientProfile()
            }
        } catch {
            self.error = "No station found at that address."
        }
    }
}
