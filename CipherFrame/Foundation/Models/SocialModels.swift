import Foundation

// MARK: - GET /following  (owner-only)

struct FollowingStation: Codable, Identifiable, Hashable {
    let uid: String
    let endpoint: String?
    let ipnsId: String?
    let mlkemPublicKey: String?
    let mldsaPublicKey: String?

    var id: String { uid }

    enum CodingKeys: String, CodingKey {
        case uid, endpoint
        case ipnsId = "ipns_id"
        case mlkemPublicKey = "mlkem_public_key"
        case mldsaPublicKey = "mldsa_public_key"
    }
}

struct FollowingListResponse: Codable {
    let status: String
    let following: [FollowingStation]
}

// MARK: - POST /profile/update

struct ProfileUpdateResponse: Codable {
    let status: String
    let profile: CipherClientProfile   // now lives in the manifest, not /profile
}

// MARK: - POST /profile/avatar

struct AvatarUploadResponse: Codable {
    let status: String
    let avatarCid: String

    enum CodingKeys: String, CodingKey {
        case status
        case avatarCid = "avatar_cid"
    }
}

// MARK: - POST /privacy/flip

struct MigratedPost: Codable, Identifiable {
    let oldCid: String
    let newCid: String?
    let status: String        // "ok" | "skipped" | "error"
    let error: String?

    var id: String { oldCid }

    enum CodingKeys: String, CodingKey {
        case oldCid = "old_cid"
        case newCid = "new_cid"
        case status, error
    }
}

struct PrivacyFlipResponse: Codable {
    let status: String
    let accountPrivacy: String
    let defaultAudienceMode: String
    let migrated: [MigratedPost]
    let migratedCount: Int
    let manifestCid: String?

    enum CodingKeys: String, CodingKey {
        case status
        case accountPrivacy = "account_privacy"
        case defaultAudienceMode = "default_audience_mode"
        case migrated
        case migratedCount = "migrated_count"
        case manifestCid = "manifest_cid"
    }
}
