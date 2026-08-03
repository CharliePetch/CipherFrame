import Foundation

// MARK: - Follow Request (outbound from our station)

struct FollowRequestPayload: Codable {
    let uid: String
    let endpoint: String
    let mlkemPublicKey: String        // ML-KEM-768 (content)
    let mldsaPublicKey: String?       // ML-DSA-65 (auth), optional
    let ipnsId: String?

    enum CodingKeys: String, CodingKey {
        case uid, endpoint
        case mlkemPublicKey = "mlkem_public_key"
        case mldsaPublicKey = "mldsa_public_key"
        case ipnsId = "ipns_id"
    }
}

struct FollowResponse: Codable {
    let status: String
    let followingCid: String?
    let followersCid: String?
    let followDecoderEnvelopesCid: String?

    enum CodingKeys: String, CodingKey {
        case status
        case followingCid = "following_cid"
        case followersCid = "followers_cid"
        case followDecoderEnvelopesCid = "follow_decoder_envelopes_cid"
    }
}

// MARK: - Unfollow

struct UnfollowRequestPayload: Codable {
    let uid: String
}

struct UnfollowResponse: Codable {
    let status: String
}

// MARK: - Inbox (follow request to target station)

struct InboxFollowRequest: Codable {
    let type: String
    let uid: String
    let devices: [InboxDevice]?
    let ipnsId: String?

    enum CodingKeys: String, CodingKey {
        case type, uid, devices
        case ipnsId = "ipns_id"
    }
}

struct InboxDevice: Codable {
    let deviceUid: String
    let mlkemPublicKey: String        // ML-KEM-768 (content)
    let mldsaPublicKey: String?       // ML-DSA-65 (auth)

    enum CodingKeys: String, CodingKey {
        case deviceUid = "device_uid"
        case mlkemPublicKey = "mlkem_public_key"
        case mldsaPublicKey = "mldsa_public_key"
    }
}

struct InboxResponse: Codable {
    let status: String
}

// MARK: - Followers List (for sharing picker)

struct CipherFollower: Codable, Identifiable, Hashable {
    let uid: String
    let alias: String?
    let endpoint: String?
    let ipnsId: String?

    var id: String { uid }

    /// Display name: alias if present, otherwise truncated UID
    var displayName: String {
        if let alias = alias, !alias.isEmpty {
            return alias
        }
        if uid.count > 12 {
            return String(uid.prefix(6)) + "..." + String(uid.suffix(4))
        }
        return uid
    }

    enum CodingKeys: String, CodingKey {
        case uid, alias, endpoint
        case ipnsId = "ipns_id"
    }
}

struct FollowersListResponse: Codable {
    let status: String
    let followers: [CipherFollower]
}

// MARK: - Share Post Response

struct SharePostResponse: Codable {
    let status: String
    let postCid: String
    let audienceMode: String?
    let audienceUids: [String]?
    let envelopesCount: Int?

    enum CodingKeys: String, CodingKey {
        case status
        case postCid = "post_cid"
        case audienceMode = "audience_mode"
        case audienceUids = "audience_uids"
        case envelopesCount = "envelopes_count"
    }
}

// MARK: - Station Admin (owner-only)

/// A follower device entry, as returned by /followers/pending (device-level rows).
struct PendingFollowerEntry: Codable, Identifiable, Hashable {
    let uid: String
    let deviceUid: String
    let alias: String?
    let allowed: String?
    let endpoint: String?
    let ipnsId: String?

    var id: String { "\(uid)::\(deviceUid)" }

    /// Display name: alias if present, otherwise a truncated UID.
    var displayName: String {
        if let alias = alias, !alias.isEmpty { return alias }
        if uid.count > 12 {
            return String(uid.prefix(6)) + "..." + String(uid.suffix(4))
        }
        return uid
    }

    enum CodingKeys: String, CodingKey {
        case uid, alias, allowed, endpoint
        case deviceUid = "device_uid"
        case ipnsId = "ipns_id"
    }
}

struct PendingFollowersResponse: Codable {
    let status: String
    let pending: [PendingFollowerEntry]
}

/// Minimal decode of /followers/approve and /followers/remove responses.
struct AdminActionResponse: Codable {
    let status: String
    let action: String?
}
