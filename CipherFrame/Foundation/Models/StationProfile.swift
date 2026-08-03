import Foundation

/// The station's protocol identity (from GET /profile). The Instagram-style
/// profile chrome (name/username/bio/link/avatar/privacy) is NOT here — it's
/// client data and lives in the manifest as `CipherClientProfile`.
struct StationProfile: Codable {
    let uid: String
    let mlkemPublicKey: String       // ML-KEM-768 (content)
    let mldsaPublicKey: String?      // ML-DSA-65 (auth); optional for read-only targets
    let endpoint: String
    let ipfsPeerId: String           // base58 libp2p peer id
    let ipnsName: String?            // base36 IPNS name (k51…), gateway-ready
    let manifestPosts: Int?
    let manifestPostsTotal: Int?
    let manifestPostsByClient: [String: Int]?

    /// Manifest CID: profile endpoint returns "manifest_cid", public.json uses "manifest_pointer"
    let manifestCid: String?
    private let manifestPointer: String?

    // MARK: - Social counts (protocol-level, derived from the follow graph)
    let followersCount: Int?
    let followingCount: Int?

    /// Resolved manifest CID from either field
    var resolvedManifestCid: String? {
        manifestCid ?? manifestPointer
    }

    /// Name to use for IPNS endpoint recovery: the gateway-ready base36 name when
    /// available, else the base58 peer id.
    var ipnsRecoveryName: String {
        (ipnsName?.isEmpty == false ? ipnsName : nil) ?? ipfsPeerId
    }

    /// Short uid for display when no client profile name is set.
    var shortUid: String {
        uid.count > 12 ? String(uid.prefix(6)) + "…" + String(uid.suffix(4)) : uid
    }

    enum CodingKeys: String, CodingKey {
        case uid
        case mlkemPublicKey = "mlkem_public_key"
        case mldsaPublicKey = "mldsa_public_key"
        case endpoint
        case ipfsPeerId = "ipfs_peer_id"
        case ipnsName = "ipns_name"
        case manifestCid = "manifest_cid"
        case manifestPointer = "manifest_pointer"
        case manifestPosts = "manifest_posts"
        case manifestPostsTotal = "manifest_posts_total"
        case manifestPostsByClient = "manifest_posts_by_client"
        case followersCount = "followers_count"
        case followingCount = "following_count"
    }
}
