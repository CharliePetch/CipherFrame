import Foundation

/// The author of a feed item — a station, with its public profile chrome.
struct FeedAuthor: Identifiable, Hashable {
    let uid: String
    let displayName: String
    let username: String?
    let avatarCid: String?
    let endpoint: String?
    let isOwn: Bool

    var id: String { uid }

    var handle: String? {
        guard let u = username, !u.isEmpty else { return nil }
        return u.hasPrefix("@") ? u : "@\(u)"
    }

    static func from(profile: StationProfile, clientProfile: CipherClientProfile?, isOwn: Bool) -> FeedAuthor {
        FeedAuthor(uid: profile.uid,
                   displayName: clientProfile?.bestName(fallbackUid: profile.uid) ?? profile.shortUid,
                   username: clientProfile?.username,
                   avatarCid: clientProfile?.avatarCid,
                   endpoint: profile.endpoint,
                   isOwn: isOwn)
    }
}

/// A fully-resolved post ready to render: author + entry + decrypted metadata +
/// the symmetric key needed to lazily decrypt its media.
struct FeedItem: Identifiable {
    let author: FeedAuthor
    let entry: CipherPostEntry
    let metadata: PostMetadata
    let symKey: Data?

    var id: String { entry.postCid }
    var createdAt: Int { entry.createdAt ?? metadata.timestamp ?? 0 }
    var date: Date { Date(timeIntervalSince1970: TimeInterval(createdAt)) }
    var kind: MediaKind { metadata.kind }
    var caption: String? { metadata.caption }
}
