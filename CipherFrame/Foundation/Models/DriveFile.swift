import Foundation

struct DriveFile: Identifiable, Hashable {
    let id: String
    let postCid: String
    let envelopesCid: String
    let filename: String
    let mimeType: String
    let fileExtension: String
    let sizeBytes: Int?
    let createdAt: Date?
    let fileCreatedAt: Date?
    let fileModifiedAt: Date?
    let tags: [String]
    let caption: String?
    let width: Int?
    let height: Int?
    let clientVersion: String?

    /// Primary tag serves as virtual folder name
    var folder: String? {
        tags.first
    }

    /// Human-readable file size
    var formattedSize: String {
        guard let bytes = sizeBytes else { return "Unknown size" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(bytes))
    }

    /// SF Symbol name for the file type
    var iconName: String {
        MIMETypeHelper.sfSymbolName(for: mimeType)
    }

    /// Whether this file type can be previewed in-app
    var isPreviewable: Bool {
        MIMETypeHelper.isPreviewable(mimeType)
    }
}

// MARK: - Metadata JSON Parsing

struct FileMetadata: Codable {
    let `extension`: String?
    let mimeType: String?
    let filename: String?
    let width: Int?
    let height: Int?
    let sizeBytes: Int?
    let caption: String?
    let createdAt: String?
    let fileCreatedAt: String?
    let fileModifiedAt: String?
    let client: String?
    let clientVersion: String?
    let tags: [String]?

    enum CodingKeys: String, CodingKey {
        case `extension`
        case mimeType = "mime_type"
        case filename
        case width, height
        case sizeBytes = "size_bytes"
        case caption
        case createdAt = "created_at"
        case fileCreatedAt = "file_created_at"
        case fileModifiedAt = "file_modified_at"
        case client
        case clientVersion = "client_version"
        case tags
    }

    func toDriveFile(postCid: String, envelopesCid: String) -> DriveFile {
        let parseISO8601: (String?) -> Date? = { str in
            guard let str else { return nil }
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter.date(from: str) ?? ISO8601DateFormatter().date(from: str)
        }

        return DriveFile(
            id: postCid,
            postCid: postCid,
            envelopesCid: envelopesCid,
            filename: filename ?? "Untitled",
            mimeType: mimeType ?? "application/octet-stream",
            fileExtension: self.extension ?? "",
            sizeBytes: sizeBytes,
            createdAt: parseISO8601(createdAt),
            fileCreatedAt: parseISO8601(fileCreatedAt),
            fileModifiedAt: parseISO8601(fileModifiedAt),
            tags: tags ?? [],
            caption: caption,
            width: width,
            height: height,
            clientVersion: clientVersion
        )
    }
}
