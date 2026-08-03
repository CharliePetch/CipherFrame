import Foundation

// MARK: - Following Graph

struct FollowingGraph: Codable {
    let version: Int
    let updatedAt: String
    let following: [FollowingEntry]

    enum CodingKeys: String, CodingKey {
        case version
        case updatedAt = "updated_at"
        case following
    }
}

struct FollowingEntry: Codable, Identifiable {
    let uid: String
    let mlkemPublicKey: String
    let mldsaPublicKey: String?
    let endpoint: String
    let ipnsId: String?

    var id: String { uid }

    enum CodingKeys: String, CodingKey {
        case uid
        case mlkemPublicKey = "mlkem_public_key"
        case mldsaPublicKey = "mldsa_public_key"
        case endpoint
        case ipnsId = "ipns_id"
    }
}

// MARK: - Followers Graph

struct FollowersGraph: Codable {
    let version: Int
    let updatedAt: String
    let followers: [FollowerEntry]

    enum CodingKeys: String, CodingKey {
        case version
        case updatedAt = "updated_at"
        case followers
    }
}

struct FollowerEntry: Codable, Identifiable {
    let uid: String
    let mlkemPublicKey: String
    let mldsaPublicKey: String?
    let deviceUid: String
    let alias: String?
    let allowed: String
    let endpoint: String?
    let ipnsId: String?

    var id: String { "\(uid)-\(deviceUid)" }

    enum CodingKeys: String, CodingKey {
        case uid
        case mlkemPublicKey = "mlkem_public_key"
        case mldsaPublicKey = "mldsa_public_key"
        case deviceUid = "device_uid"
        case alias, allowed, endpoint
        case ipnsId = "ipns_id"
    }
}

// MARK: - Follow Decoder Envelopes

struct FollowDecoderEnvelopes: Codable {
    let version: Int
    let envelopes: [String: [DeviceEnvelope]]
}

struct DeviceEnvelope: Codable {
    let deviceUid: String
    let envelope: String

    enum CodingKeys: String, CodingKey {
        case deviceUid = "device_uid"
        case envelope
    }
}
