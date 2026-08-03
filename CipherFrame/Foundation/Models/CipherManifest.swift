import Foundation

// MARK: - Media kind

enum MediaKind: String, Codable {
    case image
    case video
}

// MARK: - Post metadata (the "cipherframe" client convention)
//
// This is the client-defined `metadata` dict carried by each post. For PUBLIC
// posts the station stores it as a plaintext JSON object; for encrypted posts
// it is SecretBox-encrypted (hex) under the post's symmetric key. Either way it
// decodes into this struct once recovered.

struct PostMetadata: Codable, Equatable {
    var caption: String?
    var timestamp: Int?            // unix seconds (mirrors the manifest entry's created_at)
    var mediaType: String?        // "image" | "video"
    var filter: String?           // applied Kodachrome-style preset name
    var width: Int?
    var height: Int?
    var mimeType: String?
    var durationSeconds: Double?  // video only
    var posterB64: String?        // video only — base64 JPEG poster frame, ~480px

    var kind: MediaKind { MediaKind(rawValue: mediaType ?? "image") ?? .image }

    /// Decoded poster image data for a video, if present.
    var posterData: Data? {
        guard let b = posterB64 else { return nil }
        return Data(base64Encoded: b)
    }

    enum CodingKeys: String, CodingKey {
        case caption, timestamp, filter, width, height
        case mediaType = "media_type"
        case mimeType = "mime_type"
        case durationSeconds = "duration"
        case posterB64 = "poster_b64"
    }

    init(caption: String? = nil, timestamp: Int? = nil, mediaType: String? = nil,
         filter: String? = nil, width: Int? = nil, height: Int? = nil, mimeType: String? = nil,
         durationSeconds: Double? = nil, posterB64: String? = nil) {
        self.caption = caption; self.timestamp = timestamp; self.mediaType = mediaType
        self.filter = filter; self.width = width; self.height = height; self.mimeType = mimeType
        self.durationSeconds = durationSeconds; self.posterB64 = posterB64
    }

    // Tolerant decoding: numeric fields may arrive as Int, Double, or numeric
    // String depending on which client/station produced the metadata.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        caption = try? c.decode(String.self, forKey: .caption)
        mediaType = try? c.decode(String.self, forKey: .mediaType)
        filter = try? c.decode(String.self, forKey: .filter)
        mimeType = try? c.decode(String.self, forKey: .mimeType)
        posterB64 = try? c.decode(String.self, forKey: .posterB64)
        timestamp = c.decodeFlexibleInt(.timestamp)
        width = c.decodeFlexibleInt(.width)
        height = c.decodeFlexibleInt(.height)
        durationSeconds = c.decodeFlexibleDouble(.durationSeconds)
    }

    /// JSON dictionary for upload as the `/post` metadata form field.
    func asDictionary() -> [String: Any] {
        var d: [String: Any] = [:]
        if let caption { d["caption"] = caption }
        if let timestamp { d["timestamp"] = timestamp }
        if let mediaType { d["media_type"] = mediaType }
        if let filter { d["filter"] = filter }
        if let width { d["width"] = width }
        if let height { d["height"] = height }
        if let mimeType { d["mime_type"] = mimeType }
        if let durationSeconds { d["duration"] = durationSeconds }
        if let posterB64 { d["poster_b64"] = posterB64 }
        return d
    }
}

// MARK: - Manifest post entry (robust: encrypted OR public)

struct CipherPostEntry: Identifiable {
    let postCid: String
    let audienceMode: String          // "public" | "all" | "specific" | "self"
    let envelopesCid: String?         // nil for public posts
    let envelopesCount: Int?
    let audienceUids: [String]?
    let createdAt: Int?               // unix seconds (added by the station)

    /// When the post is public, the plaintext metadata is here.
    let publicMetadata: PostMetadata?
    /// When the post is encrypted, the SecretBox(metadata) hex is here.
    let encryptedMetadataHex: String?

    var id: String { postCid }

    /// Public posts are unencrypted plaintext on IPFS.
    var isPublic: Bool { audienceMode == "public" }
}

extension CipherPostEntry: Decodable {
    enum CodingKeys: String, CodingKey {
        case postCid = "post_cid"
        case audienceMode = "audience_mode"
        case envelopesCid = "envelopes_cid"
        case envelopesCount = "envelopes_count"
        case audienceUids = "audience_uids"
        case createdAt = "created_at"
        case encrypted
        case metadata
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        postCid = try c.decode(String.self, forKey: .postCid)
        audienceMode = (try? c.decode(String.self, forKey: .audienceMode)) ?? "self"
        envelopesCid = try? c.decode(String.self, forKey: .envelopesCid)
        envelopesCount = try? c.decode(Int.self, forKey: .envelopesCount)
        audienceUids = try? c.decode([String].self, forKey: .audienceUids)
        // Tolerant: another station may emit created_at as a float or numeric string.
        createdAt = c.decodeFlexibleInt(.createdAt)

        // `metadata` is either a hex String (encrypted) or a JSON object (public).
        if let hex = try? c.decode(String.self, forKey: .metadata) {
            encryptedMetadataHex = hex
            publicMetadata = nil
        } else if let plain = try? c.decode(PostMetadata.self, forKey: .metadata) {
            publicMetadata = plain
            encryptedMetadataHex = nil
        } else {
            encryptedMetadataHex = nil
            publicMetadata = nil
        }
    }
}

// MARK: - Manifest container (new "clients" schema + old single-bucket fallback)

struct CipherManifest: Decodable {
    let clients: [String: CipherClientBucket]?
    let posts: [FailableDecodable<CipherPostEntry>]?   // legacy flat schema

    /// Posts for a given client bucket (default "cipherframe"), newest-CID order
    /// preserved as stored. Malformed entries are skipped rather than failing the
    /// whole manifest.
    func posts(client: String = Constants.clientName) -> [CipherPostEntry] {
        if let bucket = clients?[client] {
            return bucket.entries
        }
        if let legacy = posts {
            return legacy.compactMap { $0.value }
        }
        return []
    }

    /// The profile chrome stored in a client's bucket (default "cipherframe").
    func clientProfile(client: String = Constants.clientName) -> CipherClientProfile? {
        clients?[client]?.profile
    }

    /// All posts across every client bucket.
    var allPosts: [CipherPostEntry] {
        if let clients {
            return clients.values.flatMap { $0.entries }
        }
        return posts?.compactMap { $0.value } ?? []
    }
}

struct CipherClientBucket: Decodable {
    private let rawPosts: [FailableDecodable<CipherPostEntry>]
    /// The Instagram-style profile chrome, namespaced under this client.
    let profile: CipherClientProfile?
    var entries: [CipherPostEntry] { rawPosts.compactMap { $0.value } }

    enum CodingKeys: String, CodingKey { case posts, profile }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rawPosts = (try? c.decode([FailableDecodable<CipherPostEntry>].self, forKey: .posts)) ?? []
        profile = try? c.decode(CipherClientProfile.self, forKey: .profile)
    }
}

// MARK: - Client profile (lives in the manifest, not public.json)

struct CipherClientProfile: Codable, Equatable {
    var displayName: String?
    var username: String?
    var bio: String?
    var link: String?
    var avatarCid: String?
    var accountPrivacy: String?      // "public" | "private"
    var defaultAudienceMode: String? // "public" | "all"
    var updatedAt: Int?

    var isPrivate: Bool { accountPrivacy == "private" }

    /// Display name → @username → nil (caller falls back to a short uid).
    private var preferredName: String? {
        if let n = displayName, !n.isEmpty { return n }
        if let u = username, !u.isEmpty { return u }
        return nil
    }

    /// "@handle" if a username is set.
    var handle: String? {
        guard let u = username, !u.isEmpty else { return nil }
        return u.hasPrefix("@") ? u : "@\(u)"
    }

    /// Best display label, falling back to a shortened uid when nothing is set.
    func bestName(fallbackUid uid: String) -> String {
        if let n = preferredName { return n }
        return uid.count > 12 ? String(uid.prefix(6)) + "…" + String(uid.suffix(4)) : uid
    }

    enum CodingKeys: String, CodingKey {
        case displayName = "display_name"
        case username, bio, link
        case avatarCid = "avatar_cid"
        case accountPrivacy = "account_privacy"
        case defaultAudienceMode = "default_audience_mode"
        case updatedAt = "updated_at"
    }
}

/// Decodes an array element to nil instead of throwing, so one bad entry doesn't
/// drop the entire manifest.
struct FailableDecodable<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

// MARK: - Per-post envelopes file (IPFS): { "v":1, "post_cid":..., "envelopes": { uid: sealed_hex } }

struct PostEnvelopes: Decodable {
    let envelopes: [String: String]
}

// MARK: - Tolerant numeric decoding (cross-station interop)

extension KeyedDecodingContainer {
    /// Decode an Int that may be encoded as Int, Double, or numeric String.
    func decodeFlexibleInt(_ key: Key) -> Int? {
        if let i = try? decode(Int.self, forKey: key) { return i }
        if let d = try? decode(Double.self, forKey: key) { return Int(d) }
        if let s = try? decode(String.self, forKey: key) {
            if let i = Int(s) { return i }
            if let d = Double(s) { return Int(d) }
        }
        return nil
    }

    /// Decode a Double that may be encoded as Double, Int, or numeric String.
    func decodeFlexibleDouble(_ key: Key) -> Double? {
        if let d = try? decode(Double.self, forKey: key) { return d }
        if let i = try? decode(Int.self, forKey: key) { return Double(i) }
        if let s = try? decode(String.self, forKey: key), let d = Double(s) { return d }
        return nil
    }
}
