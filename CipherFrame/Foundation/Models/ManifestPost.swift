import Foundation

struct ManifestPost: Codable, Identifiable {
    let postCid: String
    let audienceMode: String
    let envelopesCid: String
    let envelopesCount: Int
    let metadata: String?

    var id: String { postCid }

    enum CodingKeys: String, CodingKey {
        case postCid = "post_cid"
        case audienceMode = "audience_mode"
        case envelopesCid = "envelopes_cid"
        case envelopesCount = "envelopes_count"
        case metadata
    }
}
