import Foundation
import Observation

@MainActor
@Observable
final class ProfileViewModel {
    /// nil == the owner's own profile.
    let targetUid: String?
    private let providedEndpoint: String?

    var profile: StationProfile?
    var clientProfile: CipherClientProfile?   // name/bio/avatar/privacy (from manifest)
    var posts: [FeedItem] = []
    var isOwn = false
    var isFollowing = false
    var isLoading = false
    var isBusy = false
    var errorText: String?

    private let env: AppEnvironment
    private let aggregator: FeedAggregator

    init(env: AppEnvironment, targetUid: String?, endpoint: String?) {
        self.env = env
        self.targetUid = targetUid
        self.providedEndpoint = endpoint
        self.aggregator = FeedAggregator(api: env.api, gateway: env.gateway, decryptor: env.decryptor)
    }

    func load() async {
        isLoading = true
        errorText = nil
        defer { isLoading = false }

        let resolvedOwn = (targetUid == nil) || (targetUid == env.myUid)
        isOwn = resolvedOwn

        if resolvedOwn {
            await env.refreshOwnProfile()
            profile = env.myProfile
            clientProfile = env.myClientProfile
        } else {
            profile = await resolveOtherProfile()
            isFollowing = await checkFollowing()
        }

        guard let profile else {
            errorText = "Couldn't load this profile."
            return
        }
        // Fetch the manifest once: client profile chrome + the post grid.
        if let cid = profile.resolvedManifestCid,
           let manifest = try? await env.gateway.fetchJSON(cid: cid, as: CipherManifest.self) {
            if !resolvedOwn { clientProfile = manifest.clientProfile() }
        }
        posts = await aggregator.posts(forProfile: profile, isOwn: resolvedOwn)
    }

    private func resolveOtherProfile() async -> StationProfile? {
        // Prefer an explicit endpoint; otherwise look it up in the following list.
        var endpoint = providedEndpoint
        if endpoint == nil {
            let following = (try? await env.api.listFollowing())?.following ?? []
            endpoint = following.first(where: { $0.uid == targetUid })?.endpoint
        }
        if let endpoint, !endpoint.isEmpty,
           let profile = try? await env.api.profile(stationURL: endpoint) {
            return profile
        }
        // Last resort: IPNS resolve via the following record's peer id.
        let following = (try? await env.api.listFollowing())?.following ?? []
        if let peerId = following.first(where: { $0.uid == targetUid })?.ipnsId, !peerId.isEmpty {
            return try? await env.gateway.resolveIPNS(peerId: peerId, as: StationProfile.self)
        }
        return nil
    }

    private func checkFollowing() async -> Bool {
        let following = (try? await env.api.listFollowing())?.following ?? []
        return following.contains { $0.uid == targetUid }
    }

    // MARK: - Follow / unfollow

    func toggleFollow() async {
        guard let profile, !isOwn else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            if isFollowing {
                try await env.unfollow(profile.uid)
                isFollowing = false
            } else {
                try await env.follow(profile)
                isFollowing = true
            }
        } catch {
            errorText = error.localizedDescription
        }
    }
}
