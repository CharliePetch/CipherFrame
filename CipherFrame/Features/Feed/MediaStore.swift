import Foundation
import UIKit

/// Loads + caches decrypted post media (images and video temp files), backed by
/// the shared `PostDecryptor`. One instance lives on `AppEnvironment` so the feed,
/// profile grid, and detail views share a cache.
///
/// Everything in here is plaintext, so it is scoped to ONE station: the in-memory
/// image cache is emptied on a switch, and decrypted video files are written
/// under that station's own temp directory rather than a shared `cipher_video_…`
/// name that a second station's post could collide with or read.
@MainActor
final class MediaStore {
    private let decryptor: PostDecryptor
    private let imageCache = NSCache<NSString, UIImage>()
    private var videoURLs: [String: URL] = [:]
    private var stationUid: String?

    init(decryptor: PostDecryptor) {
        self.decryptor = decryptor
        imageCache.countLimit = 120
    }

    /// Point the store at a station, dropping the previous one's decrypted media
    /// from memory. Its files stay on disk under their own directory, so
    /// switching back doesn't re-download; unpairing deletes them (`StationScope`).
    func activate(stationUid: String?) {
        guard stationUid != self.stationUid else { return }
        self.stationUid = stationUid
        imageCache.removeAllObjects()
        videoURLs.removeAll()
    }

    /// Decrypted full image for a post (images only).
    func image(for item: FeedItem) async -> UIImage? {
        let key = item.id as NSString
        if let cached = imageCache.object(forKey: key) { return cached }
        // `author.uid` is the station whose manifest listed this post — the one
        // that has the bytes pinned. Passing it lets the fetch skip the gateways
        // when we are paired to it.
        guard let data = await decryptor.loadMedia(entry: item.entry, symKey: item.symKey, publishedBy: item.author.uid),
              let img = UIImage(data: data) else { return nil }
        imageCache.setObject(img, forKey: key)
        return img
    }

    /// Decrypted video written to a temp file for AVPlayer.
    func videoFileURL(for item: FeedItem) async -> URL? {
        guard let stationUid else { return nil }
        if let url = videoURLs[item.id], FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        guard let data = await decryptor.loadMedia(entry: item.entry, symKey: item.symKey, publishedBy: item.author.uid) else { return nil }
        let url = StationScope.temporaryDirectory(for: stationUid)
            .appendingPathComponent("video_\(item.id).mp4")
        do {
            try data.write(to: url, options: .atomic)
            videoURLs[item.id] = url
            return url
        } catch {
            print("[CipherFrame] video write failed: \(error.localizedDescription)")
            return nil
        }
    }
}
