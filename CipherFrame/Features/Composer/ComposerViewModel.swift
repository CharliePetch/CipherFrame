import SwiftUI
import Observation
import CoreImage
import AVFoundation
import UIKit

/// Audience options offered in the composer, mapped to the station's
/// `audience_mode` strings.
enum ComposerAudience: String, CaseIterable, Identifiable {
    case publicPost   // "public" — readable by anyone, unencrypted & permanent
    case followers    // "all"    — all approved followers
    case closeFriends // "specific" — a hand-picked subset

    var id: String { rawValue }

    /// The `audience_mode` string passed to `createPost`.
    var apiMode: String {
        switch self {
        case .publicPost:   return "public"
        case .followers:    return "all"
        case .closeFriends: return "specific"
        }
    }

    var title: String {
        switch self {
        case .publicPost:   return "Public"
        case .followers:    return "Followers"
        case .closeFriends: return "Close Friends"
        }
    }

    var systemImage: String {
        switch self {
        case .publicPost:   return "globe"
        case .followers:    return "person.2.fill"
        case .closeFriends: return "star.fill"
        }
    }

    var subtitle: String {
        switch self {
        case .publicPost:   return "Anyone can see this post"
        case .followers:    return "Only your approved followers"
        case .closeFriends: return "Only people you choose"
        }
    }

    /// Map the profile's `default_audience_mode` to a starting selection.
    static func defaultFrom(profileMode: String?) -> ComposerAudience {
        profileMode == "all" ? .followers : .publicPost
    }
}

/// The steps of the composer flow, used as `NavigationStack` path values.
enum ComposerStep: Hashable {
    case edit       // image filter screen / video preview
    case caption    // caption + audience
}

/// What the user picked, normalised into a working item the flow operates on.
enum ComposerSource: Equatable {
    case image(UIImage)
    case video(URL)

    var isVideo: Bool {
        if case .video = self { return true }
        return false
    }
}

/// Drives the entire composer: holds the picked media, the selected filter,
/// caption + audience, and performs the export + upload. UI binds to it via
/// `@Bindable`.
@MainActor
@Observable
final class ComposerViewModel {

    // MARK: - Navigation
    var path: [ComposerStep] = []

    // MARK: - Source
    var source: ComposerSource?

    // MARK: - Image editing
    let presets: [FilterPreset] = KodachromeFilters.all
    var selectedPreset: FilterPreset = KodachromeFilters.original

    /// The full-resolution source CIImage (upright). Built once when an image
    /// is chosen and reused for the main preview + final export.
    private(set) var sourceCIImage: CIImage?

    /// Small downscaled source used to render the thumbnail strip cheaply.
    private(set) var thumbnailSource: CIImage?

    /// Rendered thumbnails keyed by preset name (small, built once).
    private(set) var thumbnails: [String: UIImage] = [:]

    /// The current full-res preview with the selected filter applied.
    private(set) var previewImage: UIImage?

    // MARK: - Caption + audience
    var caption: String = ""
    var audience: ComposerAudience = .publicPost
    var followers: [CipherFollower] = []
    var selectedFollowerUids: Set<String> = []
    var isLoadingFollowers = false
    var followersError: String?

    // MARK: - Upload
    var isUploading = false
    var uploadError: String?

    private let engine = FilterEngine.shared

    /// Largest video we'll read into memory for v1 (50 MB).
    private let maxVideoBytes = 50 * 1024 * 1024

    // MARK: - Source intake

    /// Accept media from a picker / camera and advance to the edit step.
    func accept(_ media: PickedMedia) {
        switch media {
        case .image(let image):
            setImage(image)
        case .video(let url):
            source = .video(url)
            sourceCIImage = nil
            thumbnailSource = nil
            thumbnails = [:]
            previewImage = nil
        }
        path = [.edit]
    }

    private func setImage(_ image: UIImage) {
        source = .image(image)
        selectedPreset = KodachromeFilters.original
        sourceCIImage = engine.ciImage(from: image)
        thumbnailSource = engine.downscaledPreview(from: image, maxDimension: 200)
        thumbnails = [:]
        // Initial preview = original.
        previewImage = sourceCIImage.flatMap { engine.render($0) } ?? image
        buildThumbnails()
    }

    /// Render every preset against the small source once.
    private func buildThumbnails() {
        guard let small = thumbnailSource else { return }
        var out: [String: UIImage] = [:]
        for preset in presets {
            if let thumb = engine.thumbnail(from: small, preset: preset) {
                out[preset.name] = thumb
            }
        }
        thumbnails = out
    }

    /// Select a filter and refresh the full-res preview.
    func selectPreset(_ preset: FilterPreset) {
        selectedPreset = preset
        guard let source = sourceCIImage else { return }
        previewImage = engine.renderFiltered(source, with: preset) ?? previewImage
    }

    // MARK: - Followers

    func loadFollowersIfNeeded(api: CipherAPIClient) async {
        guard followers.isEmpty, !isLoadingFollowers else { return }
        isLoadingFollowers = true
        followersError = nil
        defer { isLoadingFollowers = false }
        do {
            let resp = try await api.fetchFollowers()
            followers = resp.followers
        } catch {
            followersError = friendlyMessage(for: error)
        }
    }

    // MARK: - Defaults

    func applyDefaultAudience(from profileMode: String?) {
        audience = ComposerAudience.defaultFrom(profileMode: profileMode)
    }

    // MARK: - Validation

    /// Whether the Share button should be enabled.
    var canShare: Bool {
        guard source != nil, !isUploading else { return false }
        if audience == .closeFriends && selectedFollowerUids.isEmpty { return false }
        return true
    }

    // MARK: - Export + upload

    /// Build the upload payload then call `createPost`. Returns true on success.
    func publish(api: CipherAPIClient) async -> Bool {
        guard let source else { return false }
        isUploading = true
        uploadError = nil
        defer { isUploading = false }

        do {
            let payload: UploadPayload
            switch source {
            case .image:
                payload = try buildImagePayload()
            case .video(let url):
                payload = try await buildVideoPayload(url: url)
            }

            let mode = audience.apiMode
            let uids: [String]? = audience == .closeFriends
                ? Array(selectedFollowerUids)
                : nil

            _ = try await api.createPost(
                fileData: payload.data,
                filename: payload.filename,
                mimeType: payload.mimeType,
                metadata: payload.metadata.asDictionary(),
                audienceMode: mode,
                audienceUids: uids
            )
            return true
        } catch {
            uploadError = friendlyMessage(for: error)
            return false
        }
    }

    private struct UploadPayload {
        let data: Data
        let filename: String
        let mimeType: String
        let metadata: PostMetadata
    }

    // MARK: Image export

    private func buildImagePayload() throws -> UploadPayload {
        guard let source = sourceCIImage else {
            throw ComposerError.exportFailed("Could not read the selected image.")
        }
        let filtered = selectedPreset.apply(source)
        guard let data = engine.jpegData(filtered, quality: 0.9) else {
            throw ComposerError.exportFailed("Could not encode the image.")
        }
        let extent = filtered.extent
        let metadata = PostMetadata(
            caption: trimmedCaption,
            timestamp: Int(Date().timeIntervalSince1970),
            mediaType: MediaKind.image.rawValue,
            filter: selectedPreset.metadataValue,
            width: extent.isInfinite ? nil : Int(extent.width.rounded()),
            height: extent.isInfinite ? nil : Int(extent.height.rounded()),
            mimeType: "image/jpeg",
            durationSeconds: nil,
            posterB64: nil
        )
        return UploadPayload(data: data, filename: "post.jpg", mimeType: "image/jpeg", metadata: metadata)
    }

    // MARK: Video export

    private func buildVideoPayload(url: URL) async throws -> UploadPayload {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw ComposerError.exportFailed("Could not read the video file.")
        }
        guard data.count <= maxVideoBytes else {
            let mb = maxVideoBytes / (1024 * 1024)
            throw ComposerError.exportFailed("This video is too large to post (limit \(mb) MB). Try a shorter clip.")
        }

        let asset = AVURLAsset(url: url)
        let duration = await loadDuration(from: asset)
        let poster = await posterFrame(from: asset)
        let size = await displaySize(of: asset)

        let metadata = PostMetadata(
            caption: trimmedCaption,
            timestamp: Int(Date().timeIntervalSince1970),
            mediaType: MediaKind.video.rawValue,
            filter: nil,
            width: size?.width,
            height: size?.height,
            mimeType: "video/mp4",
            durationSeconds: duration,
            posterB64: poster
        )
        return UploadPayload(data: data, filename: "post.mp4", mimeType: "video/mp4", metadata: metadata)
    }

    /// The clip's on-screen dimensions, so the feed can lay a video out at its
    /// real shape instead of assuming square (these were previously left nil).
    ///
    /// `naturalSize` alone is not enough: a clip filmed in portrait is often
    /// stored as landscape pixels plus a 90° `preferredTransform`, so reading
    /// the raw size would report a portrait video as landscape. Applying the
    /// transform first is what makes the two agree.
    private func displaySize(of asset: AVURLAsset) async -> (width: Int, height: Int)? {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let natural = try? await track.load(.naturalSize),
              let transform = try? await track.load(.preferredTransform) else { return nil }
        let oriented = natural.applying(transform)
        let w = Int(abs(oriented.width).rounded())
        let h = Int(abs(oriented.height).rounded())
        guard w > 0, h > 0 else { return nil }
        return (w, h)
    }

    /// Load the clip duration in seconds (nil if unavailable).
    private func loadDuration(from asset: AVURLAsset) async -> Double? {
        do {
            let cm = try await asset.load(.duration)
            let seconds = CMTimeGetSeconds(cm)
            return seconds.isFinite && seconds > 0 ? seconds : nil
        } catch {
            return nil
        }
    }

    /// Generate a base64 JPEG poster frame (~480px) at t=0.
    private func posterFrame(from asset: AVURLAsset) async -> String? {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 480)
        do {
            let cg = try await generator.image(at: .zero).image
            let image = UIImage(cgImage: cg)
            return image.jpegData(compressionQuality: 0.7)?.base64EncodedString()
        } catch {
            return nil
        }
    }

    // MARK: - Helpers

    private var trimmedCaption: String? {
        let t = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private func friendlyMessage(for error: Error) -> String {
        if let composer = error as? ComposerError { return composer.message }
        if let api = error as? APIError { return api.localizedDescription }
        return error.localizedDescription
    }
}

/// Composer-local errors with user-facing copy.
enum ComposerError: LocalizedError {
    case exportFailed(String)

    var message: String {
        switch self {
        case .exportFailed(let m): return m
        }
    }
    var errorDescription: String? { message }
}
