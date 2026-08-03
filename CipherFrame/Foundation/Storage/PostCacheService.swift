import Foundation

/// Caches decrypted metadata (DriveFile) and symmetric keys per postCid.
/// Persisted to disk so cache survives app restarts.
/// On manifest reload, only new/unseen posts require a rewrap call.
///
/// One instance per station: this file holds plaintext symmetric keys, and
/// `prune(keepingOnly:)` runs against one station's manifest — pointed at a
/// shared file it would delete another station's entries. The `stationUid` is
/// required rather than defaulted so a future call site cannot quietly get the
/// old global file back.
final class PostCacheService {

    // MARK: - Cache Entry

    struct CachedPost: Codable {
        let postCid: String
        let envelopesCid: String
        let symmetricKeyHex: String
        let file: CachedFileData
    }

    struct CachedFileData: Codable {
        let filename: String
        let mimeType: String
        let fileExtension: String
        let sizeBytes: Int?
        let createdAt: String?   // ISO8601 string
        let fileCreatedAt: String?
        let fileModifiedAt: String?
        let tags: [String]
        let caption: String?
        let width: Int?
        let height: Int?
        let clientVersion: String?
    }

    // MARK: - State

    private var cache: [String: CachedPost] = [:]  // keyed by postCid
    private let cacheURL: URL
    private let queue = DispatchQueue(label: "com.cipherframe.postcache", qos: .utility)

    // MARK: - Init

    init(stationUid: String) {
        self.cacheURL = StationScope.cacheDirectory(for: stationUid)
            .appendingPathComponent("post_cache.json")
        loadFromDisk()
    }

    // MARK: - Public API

    /// Check if a post is already cached
    func isCached(postCid: String) -> Bool {
        cache[postCid] != nil
    }

    /// Get a cached DriveFile + symmetric key
    func get(postCid: String) -> (file: DriveFile, symmetricKey: Data)? {
        guard let entry = cache[postCid] else { return nil }
        guard let keyData = Data(hexString: entry.symmetricKeyHex) else { return nil }
        let file = entry.toDriveFile()
        return (file, keyData)
    }

    /// Get just the cached symmetric key
    func getSymmetricKey(postCid: String) -> Data? {
        guard let entry = cache[postCid] else { return nil }
        return Data(hexString: entry.symmetricKeyHex)
    }

    /// Store a newly decrypted post
    func store(postCid: String, envelopesCid: String, file: DriveFile, symmetricKey: Data) {
        let entry = CachedPost(
            postCid: postCid,
            envelopesCid: envelopesCid,
            symmetricKeyHex: symmetricKey.hexEncodedString(),
            file: CachedFileData(
                filename: file.filename,
                mimeType: file.mimeType,
                fileExtension: file.fileExtension,
                sizeBytes: file.sizeBytes,
                createdAt: file.createdAt.map { ISO8601DateFormatter().string(from: $0) },
                fileCreatedAt: file.fileCreatedAt.map { ISO8601DateFormatter().string(from: $0) },
                fileModifiedAt: file.fileModifiedAt.map { ISO8601DateFormatter().string(from: $0) },
                tags: file.tags,
                caption: file.caption,
                width: file.width,
                height: file.height,
                clientVersion: file.clientVersion
            )
        )
        cache[postCid] = entry
    }

    /// Remove a post from cache (e.g., after deletion)
    func remove(postCid: String) {
        cache.removeValue(forKey: postCid)
        persistToDisk()
    }

    /// Prune cache entries that are no longer in the manifest.
    /// Call after loading the manifest to evict deleted posts.
    func prune(keepingOnly postCids: Set<String>) {
        let before = cache.count
        cache = cache.filter { postCids.contains($0.key) }
        let removed = before - cache.count
        if removed > 0 {
            print("[CipherFrame] Cache pruned: removed \(removed) stale entries")
        }
    }

    /// Persist current cache to disk. Call after a batch of stores.
    func save() {
        persistToDisk()
    }

    /// Clear entire cache
    func clear() {
        cache.removeAll()
        try? FileManager.default.removeItem(at: cacheURL)
    }

    /// Number of cached posts
    var count: Int { cache.count }

    /// Return all cached files with their symmetric keys (for offline fallback)
    func getAllCached() -> [(file: DriveFile, symmetricKey: Data)] {
        cache.values.compactMap { entry in
            guard let keyData = Data(hexString: entry.symmetricKeyHex) else { return nil }
            return (entry.toDriveFile(), keyData)
        }
    }

    // MARK: - Disk Persistence

    private func loadFromDisk() {
        guard FileManager.default.fileExists(atPath: cacheURL.path) else { return }
        do {
            let data = try Data(contentsOf: cacheURL)
            let entries = try JSONDecoder().decode([String: CachedPost].self, from: data)
            cache = entries
            print("[CipherFrame] Post cache loaded: \(cache.count) entries")
        } catch {
            print("[CipherFrame] Failed to load post cache: \(error.localizedDescription)")
            cache = [:]
        }
    }

    private func persistToDisk() {
        queue.async { [cache, cacheURL] in
            do {
                let data = try JSONEncoder().encode(cache)
                try data.write(to: cacheURL, options: .atomic)
            } catch {
                print("[CipherFrame] Failed to persist post cache: \(error.localizedDescription)")
            }
        }
    }
}

// MARK: - CachedPost → DriveFile

extension PostCacheService.CachedPost {
    func toDriveFile() -> DriveFile {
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
            filename: file.filename,
            mimeType: file.mimeType,
            fileExtension: file.fileExtension,
            sizeBytes: file.sizeBytes,
            createdAt: parseISO8601(file.createdAt),
            fileCreatedAt: parseISO8601(file.fileCreatedAt),
            fileModifiedAt: parseISO8601(file.fileModifiedAt),
            tags: file.tags,
            caption: file.caption,
            width: file.width,
            height: file.height,
            clientVersion: file.clientVersion
        )
    }
}
