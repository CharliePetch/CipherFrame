import Foundation

/// Manages saving and deleting decrypted files to the device's Documents directory.
/// Files are stored in a per-station "CipherDownloads/<station>" subfolder, keyed
/// by postCid. A lightweight JSON index tracks which files have been saved.
///
/// Per station, not a process-wide singleton: these are decrypted files, and
/// unpairing a station deletes its folder (see `StationScope.deleteAllData`).
final class LocalFileService {

    private static var instances: [String: LocalFileService] = [:]

    static func forStation(_ stationUid: String) -> LocalFileService {
        if let existing = instances[stationUid] { return existing }
        let created = LocalFileService(stationUid: stationUid)
        instances[stationUid] = created
        return created
    }

    // MARK: - Index Entry

    struct SavedFile: Codable {
        let postCid: String
        let filename: String
        let mimeType: String
        let savedAt: Date
    }

    // MARK: - State

    private var index: [String: SavedFile] = [:]  // keyed by postCid
    private let downloadsDir: URL
    private let indexURL: URL

    // MARK: - Init

    private init(stationUid: String) {
        self.downloadsDir = StationScope.downloadsDirectory(for: stationUid)
        self.indexURL = downloadsDir.appendingPathComponent(".cipher_downloads_index.json")
        loadIndex()
    }

    // MARK: - Public API

    /// Check if a file is saved locally
    func isSaved(postCid: String) -> Bool {
        guard index[postCid] != nil else { return false }
        // Also verify the actual file still exists on disk
        let fileURL = fileURL(for: postCid)
        return FileManager.default.fileExists(atPath: fileURL.path)
    }

    /// Save decrypted file data to the device
    func save(postCid: String, filename: String, mimeType: String, data: Data) throws {
        // Add to index FIRST so fileURL can resolve the correct filename
        index[postCid] = SavedFile(
            postCid: postCid,
            filename: filename,
            mimeType: mimeType,
            savedAt: Date()
        )

        let postDir = downloadsDir.appendingPathComponent(postCid, isDirectory: true)
        try FileManager.default.createDirectory(at: postDir, withIntermediateDirectories: true)

        let destURL = postDir.appendingPathComponent(filename)
        try data.write(to: destURL, options: .atomic)

        persistIndex()
    }

    /// Delete a saved file from the device
    func delete(postCid: String) {
        // Remove entire postCid directory (contains the file)
        let postDir = downloadsDir.appendingPathComponent(postCid, isDirectory: true)
        try? FileManager.default.removeItem(at: postDir)
        index.removeValue(forKey: postCid)
        persistIndex()
    }

    /// Get the local file URL for a saved file (for opening in other apps, etc.)
    func localURL(for postCid: String) -> URL? {
        guard isSaved(postCid: postCid) else { return nil }
        return fileURL(for: postCid)
    }

    /// Get info about a saved file
    func savedFileInfo(postCid: String) -> SavedFile? {
        guard isSaved(postCid: postCid) else { return nil }
        return index[postCid]
    }

    // MARK: - Private

    private func fileURL(for postCid: String) -> URL {
        // Use postCid as the directory name, store original filename inside
        // This avoids filename collisions between different files
        let postDir = downloadsDir.appendingPathComponent(postCid, isDirectory: true)
        let filename = index[postCid]?.filename ?? "file"
        return postDir.appendingPathComponent(filename)
    }

    private func loadIndex() {
        guard FileManager.default.fileExists(atPath: indexURL.path) else { return }
        do {
            let data = try Data(contentsOf: indexURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            index = try decoder.decode([String: SavedFile].self, from: data)
        } catch {
            print("[CipherFrame] Failed to load downloads index: \(error.localizedDescription)")
            index = [:]
        }
    }

    private func persistIndex() {
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(index)
            try data.write(to: indexURL, options: .atomic)
        } catch {
            print("[CipherFrame] Failed to persist downloads index: \(error.localizedDescription)")
        }
    }
}
