import Foundation

struct StorageInfo: Codable {
    let ipfs: IPFSStorageInfo?
    let device: DeviceStorageInfo?
    let clients: [String: ClientStorageInfo]?
    let totalContentBytes: Int?

    enum CodingKeys: String, CodingKey {
        case ipfs, device, clients
        case totalContentBytes = "total_content_bytes"
    }
}

struct IPFSStorageInfo: Codable {
    let repoSizeBytes: Int
    let storageMaxBytes: Int
    let numObjects: Int
    let usedPercent: Double

    enum CodingKeys: String, CodingKey {
        case repoSizeBytes = "repo_size_bytes"
        case storageMaxBytes = "storage_max_bytes"
        case numObjects = "num_objects"
        case usedPercent = "used_percent"
    }
}

struct DeviceStorageInfo: Codable {
    let totalBytes: Int
    let usedBytes: Int
    let freeBytes: Int
    let usedPercent: Double

    enum CodingKeys: String, CodingKey {
        case totalBytes = "total_bytes"
        case usedBytes = "used_bytes"
        case freeBytes = "free_bytes"
        case usedPercent = "used_percent"
    }
}

struct ClientStorageInfo: Codable {
    let sizeBytes: Int
    let postCount: Int
    let percentOfRepo: Double

    enum CodingKeys: String, CodingKey {
        case sizeBytes = "size_bytes"
        case postCount = "post_count"
        case percentOfRepo = "percent_of_repo"
    }
}
