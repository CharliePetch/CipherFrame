import Foundation

struct Manifest: Codable {
    let clients: [String: ClientManifest]
}

struct ClientManifest: Codable {
    let posts: [ManifestPost]
}
