import Foundation

struct RewrapResponse: Codable {
    let status: String
    let result: RewrapResult
}

struct RewrapResult: Codable {
    let status: String
    let uid: String
    let deviceUid: String
    let postCid: String
    let envelope: String

    enum CodingKeys: String, CodingKey {
        case status, uid
        case deviceUid = "device_uid"
        case postCid = "post_cid"
        case envelope
    }
}
