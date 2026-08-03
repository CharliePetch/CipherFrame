import UIKit
import AVFoundation
import PDFKit

/// Caches low-res JPEG thumbnail images per postCid.
/// Thumbnails are stored as individual files in a dedicated cache directory.
/// Generated lazily — only when the user opens a file that doesn't have a thumbnail yet.
///
/// One instance per station: a thumbnail is decrypted content, and
/// `prune(keepingOnly:)` against one station's manifest would evict another
/// station's files out of a shared directory.
final class ThumbnailCacheService {

    // MARK: - Constants

    static let thumbnailMaxDimension: CGFloat = 200  // pixels (retina-ready)
    static let jpegCompressionQuality: CGFloat = 0.6

    // MARK: - State

    /// In-memory index of postCids that have cached thumbnails.
    /// Populated by scanning the cache directory on init.
    private var cachedPostCids: Set<String> = []

    private let cacheDirectory: URL
    private let queue = DispatchQueue(label: "com.cipherframe.thumbnailcache", qos: .utility)

    // MARK: - Init

    init(stationUid: String) {
        self.cacheDirectory = StationScope.cacheDirectory(for: stationUid)
            .appendingPathComponent("thumbnails", isDirectory: true)
        ensureDirectoryExists()
        loadIndex()
    }

    // MARK: - Public API

    /// Check if a thumbnail exists for the given postCid (O(1) in-memory check)
    func hasThumbnail(for postCid: String) -> Bool {
        cachedPostCids.contains(postCid)
    }

    /// Load thumbnail UIImage from disk. Returns nil if not cached.
    func loadThumbnail(for postCid: String) -> UIImage? {
        guard cachedPostCids.contains(postCid) else { return nil }
        let url = thumbnailURL(for: postCid)
        guard let data = try? Data(contentsOf: url) else {
            // File disappeared — remove from index
            cachedPostCids.remove(postCid)
            return nil
        }
        return UIImage(data: data)
    }

    /// Generate and store a thumbnail in the background. Non-blocking.
    /// Only generates if:
    ///   1. No thumbnail already cached for this postCid
    ///   2. The mimeType is a supported thumbnail type (image, video, pdf)
    func generateThumbnailIfNeeded(postCid: String, mimeType: String, data: Data) {
        guard !hasThumbnail(for: postCid) else { return }
        guard Self.supportsThumbnail(mimeType: mimeType) else { return }

        queue.async { [weak self] in
            guard let self else { return }
            guard let thumbnail = self.createThumbnail(mimeType: mimeType, data: data) else {
                return
            }
            guard let jpegData = thumbnail.jpegData(compressionQuality: Self.jpegCompressionQuality) else {
                return
            }

            let url = self.thumbnailURL(for: postCid)
            do {
                try jpegData.write(to: url, options: .atomic)
                self.cachedPostCids.insert(postCid)
                print("[CipherFrame] Thumbnail cached for \(postCid.prefix(12))... (\(jpegData.count) bytes)")
            } catch {
                print("[CipherFrame] Failed to write thumbnail: \(error.localizedDescription)")
            }
        }
    }

    /// Remove thumbnail for a specific postCid (called when file is deleted)
    func remove(postCid: String) {
        cachedPostCids.remove(postCid)
        let url = thumbnailURL(for: postCid)
        queue.async {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Prune thumbnails whose postCids are no longer in the manifest.
    func prune(keepingOnly postCids: Set<String>) {
        let toRemove = cachedPostCids.subtracting(postCids)
        guard !toRemove.isEmpty else { return }

        for cid in toRemove {
            cachedPostCids.remove(cid)
        }

        queue.async { [cacheDirectory] in
            for cid in toRemove {
                let url = cacheDirectory.appendingPathComponent("\(cid).jpg")
                try? FileManager.default.removeItem(at: url)
            }
            print("[CipherFrame] Thumbnail cache pruned: removed \(toRemove.count) stale entries")
        }
    }

    /// Clear entire thumbnail cache
    func clear() {
        cachedPostCids.removeAll()
        queue.async { [cacheDirectory] in
            try? FileManager.default.removeItem(at: cacheDirectory)
            try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        }
    }

    /// Number of cached thumbnails
    var count: Int { cachedPostCids.count }

    // MARK: - Thumbnail Type Check

    /// Whether the given MIME type supports thumbnail generation
    static func supportsThumbnail(mimeType: String) -> Bool {
        let lower = mimeType.lowercased()
        return lower.hasPrefix("image/") ||
               lower.hasPrefix("video/") ||
               lower == "application/pdf"
    }

    // MARK: - Private: Thumbnail Generation

    private func createThumbnail(mimeType: String, data: Data) -> UIImage? {
        let lower = mimeType.lowercased()

        if lower == "image/gif" {
            return thumbnailFromGIF(data: data)
        } else if lower.hasPrefix("image/") {
            return thumbnailFromImage(data: data)
        } else if lower.hasPrefix("video/") {
            return thumbnailFromVideo(data: data, mimeType: lower)
        } else if lower == "application/pdf" {
            return thumbnailFromPDF(data: data)
        }
        return nil
    }

    /// Standard image: memory-efficient downsampling via ImageIO
    private func thumbnailFromImage(data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceThumbnailMaxPixelSize: Self.thumbnailMaxDimension,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    /// GIF: extract first frame only, then downscale
    private func thumbnailFromGIF(data: Data) -> UIImage? {
        // Same as image — ImageIO extracts frame 0 and downscales
        return thumbnailFromImage(data: data)
    }

    /// Video: write to temp file, extract first frame via AVAssetImageGenerator
    private func thumbnailFromVideo(data: Data, mimeType: String) -> UIImage? {
        let ext = videoExtension(for: mimeType)
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(ext)

        defer { try? FileManager.default.removeItem(at: tempURL) }

        do {
            try data.write(to: tempURL)
        } catch {
            return nil
        }

        let asset = AVURLAsset(url: tempURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(
            width: Self.thumbnailMaxDimension,
            height: Self.thumbnailMaxDimension
        )

        do {
            let cgImage = try generator.copyCGImage(at: .zero, actualTime: nil)
            return UIImage(cgImage: cgImage)
        } catch {
            print("[CipherFrame] Video thumbnail extraction failed: \(error.localizedDescription)")
            return nil
        }
    }

    /// PDF: render the first page to a bitmap
    private func thumbnailFromPDF(data: Data) -> UIImage? {
        guard let document = PDFDocument(data: data),
              let page = document.page(at: 0) else { return nil }

        let pageRect = page.bounds(for: .mediaBox)
        let scale = min(
            Self.thumbnailMaxDimension / pageRect.width,
            Self.thumbnailMaxDimension / pageRect.height
        )
        let thumbnailSize = CGSize(
            width: pageRect.width * scale,
            height: pageRect.height * scale
        )

        let renderer = UIGraphicsImageRenderer(size: thumbnailSize)
        return renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: thumbnailSize))

            context.cgContext.translateBy(x: 0, y: thumbnailSize.height)
            context.cgContext.scaleBy(x: scale, y: -scale)
            page.draw(with: .mediaBox, to: context.cgContext)
        }
    }

    // MARK: - Private: Filesystem Helpers

    private func thumbnailURL(for postCid: String) -> URL {
        cacheDirectory.appendingPathComponent("\(postCid).jpg")
    }

    private func ensureDirectoryExists() {
        if !FileManager.default.fileExists(atPath: cacheDirectory.path) {
            try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        }
    }

    /// Scan cache directory to build the in-memory postCid index
    private func loadIndex() {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: cacheDirectory, includingPropertiesForKeys: nil
        ) else { return }

        for file in files where file.pathExtension == "jpg" {
            let postCid = file.deletingPathExtension().lastPathComponent
            cachedPostCids.insert(postCid)
        }
        if !cachedPostCids.isEmpty {
            print("[CipherFrame] Thumbnail cache loaded: \(cachedPostCids.count) entries")
        }
    }

    private func videoExtension(for mimeType: String) -> String {
        switch mimeType {
        case "video/mp4": return "mp4"
        case "video/quicktime": return "mov"
        case "video/x-m4v": return "m4v"
        case "video/webm": return "webm"
        default: return "mp4"
        }
    }
}
