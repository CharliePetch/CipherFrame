import Foundation

struct PostUploadResponse: Codable {
    let status: String
    let cid: String
    let envelopesCid: String?
    let audienceMode: String?
    let audienceUids: [String]?
    let followersRaw: Int?
    let followersUsed: Int?
    let manifestPosts: Int?

    enum CodingKeys: String, CodingKey {
        case status, cid
        case envelopesCid = "envelopes_cid"
        case audienceMode = "audience_mode"
        case audienceUids = "audience_uids"
        case followersRaw = "followers_raw"
        case followersUsed = "followers_used"
        case manifestPosts = "manifest_posts"
    }
}

struct PostDeleteResponse: Codable {
    let status: String
    let postCid: String
    let client: String?
    let manifestPosts: Int?

    enum CodingKeys: String, CodingKey {
        case status
        case postCid = "post_cid"
        case client
        case manifestPosts = "manifest_posts"
    }
}
