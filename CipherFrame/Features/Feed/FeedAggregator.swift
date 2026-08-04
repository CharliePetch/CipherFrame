import Foundation

/// Builds the chronological home feed entirely client-side: there is no server
/// timeline. For the owner's station plus every followed station it resolves the
/// manifest, decrypts each post's metadata, and merge-sorts by timestamp.
@MainActor
final class FeedAggregator {
    private let api: CipherAPIClient
    private let gateway: IPFSGateway
    private let decryptor: PostDecryptor

    init(api: CipherAPIClient, gateway: IPFSGateway, decryptor: PostDecryptor) {
        self.api = api
        self.gateway = gateway
        self.decryptor = decryptor
    }

    /// A source station to pull posts from.
    private struct Source {
        let profile: StationProfile
        let isOwn: Bool
    }

    /// Aggregate the home feed. `ownProfile` is the cached owner profile (so we
    /// don't refetch it). Returns items newest-first.
    func buildFeed(ownProfile: StationProfile?) async -> [FeedItem] {
        let sources = await resolveSources(ownProfile: ownProfile)

        // Fan out: pull + decrypt each source's posts concurrently.
        var items: [FeedItem] = []
        await withTaskGroup(of: [FeedItem].self) { group in
            for source in sources {
                group.addTask { [weak self] in
                    await self?.posts(from: source) ?? []
                }
            }
            for await batch in group { items.append(contentsOf: batch) }
        }

        return items.sorted { $0.createdAt > $1.createdAt }
    }

    /// Posts for a single profile (used by the profile screen grid).
    func posts(forProfile profile: StationProfile, isOwn: Bool) async -> [FeedItem] {
        await posts(from: Source(profile: profile, isOwn: isOwn))
    }

    // MARK: - Sources

    private func resolveSources(ownProfile: StationProfile?) async -> [Source] {
        var sources: [Source] = []

        // Own station first (the caller refreshes this before building the feed).
        if let own = ownProfile {
            sources.append(Source(profile: own, isOwn: true))
        }

        // Followed stations.
        let following = (try? await api.listFollowing())?.following ?? []
        await withTaskGroup(of: Source?.self) { group in
            for entry in following {
                group.addTask { [weak self] in
                    guard let self, let profile = await self.resolveFollowedProfile(entry) else { return nil }
                    return Source(profile: profile, isOwn: false)
                }
            }
            for await s in group { if let s { sources.append(s) } }
        }
        return sources
    }

    /// Fetch a followed station's profile, falling back to IPNS if its endpoint moved.
    private func resolveFollowedProfile(_ entry: FollowingStation) async -> StationProfile? {
        if let endpoint = entry.endpoint, !endpoint.isEmpty,
           let profile = try? await api.profile(stationURL: endpoint) {
            return profile
        }
        if let peerId = entry.ipnsId, !peerId.isEmpty,
           let profile = try? await gateway.resolveIPNS(peerId: peerId, as: StationProfile.self) {
            return profile
        }
        return nil
    }

    // MARK: - Per-source posts

    private func posts(from source: Source) async -> [FeedItem] {
        guard let manifestCid = source.profile.resolvedManifestCid,
              let manifest = try? await gateway.fetchJSON(cid: manifestCid, as: CipherManifest.self) else {
            return []
        }
        let author = FeedAuthor.from(profile: source.profile,
                                     clientProfile: manifest.clientProfile(),
                                     isOwn: source.isOwn)
        let entries = manifest.posts(client: Constants.clientName)

        var items: [FeedItem] = []
        await withTaskGroup(of: FeedItem?.self) { group in
            for entry in entries {
                group.addTask { [weak self] in
                    guard let self else { return nil }
                    // The manifest we just read belongs to this profile, so its
                    // station is the publisher of every cid in it. That is the
                    // whole ownership question — no CID→station guessing.
                    //
                    // For a FOLLOWED station this uid is untrusted: it comes from
                    // that station's own /profile response, so it can claim to be
                    // any uid it likes, including ours. The consequence is bounded
                    // and it fails closed — the endpoint and signing key are looked
                    // up from the uid in our own credential store, never taken from
                    // the response, so the worst a liar achieves is making us ask
                    // OUR station for THEIR cid, which station_owns_cid 404s. Keep
                    // it that way: the moment anything derives a host or a key from
                    // a remote-supplied uid, this becomes a real hole.
                    guard let resolved = await self.decryptor.resolve(entry: entry,
                                                                      isOwn: source.isOwn,
                                                                      publishedBy: source.profile.uid) else {
                        return nil   // not addressed to us / undecryptable — skip
                    }
                    return FeedItem(author: author, entry: entry, metadata: resolved.metadata, symKey: resolved.symKey)
                }
            }
            for await item in group { if let item { items.append(item) } }
        }
        return items
    }
}
