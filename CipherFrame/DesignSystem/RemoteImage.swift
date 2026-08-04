import SwiftUI

/// Simple process-wide cache for public IPFS images (avatars, public post media)
/// fetched by CID through the gateway.
@MainActor
final class PublicImageCache {
    static let shared = PublicImageCache()
    private let cache = NSCache<NSString, UIImage>()
    private init() { cache.countLimit = 200 }

    func image(for cid: String) -> UIImage? { cache.object(forKey: cid as NSString) }
    func store(_ image: UIImage, for cid: String) { cache.setObject(image, forKey: cid as NSString) }

    /// Emptied when the active station changes. Avatars are public and
    /// content-addressed, so nothing here is secret — but the set of faces held
    /// in memory is itself a picture of who one station follows, and it should
    /// not carry over into another identity's session.
    func clear() { cache.removeAllObjects() }
}

/// Async image loaded from a public CID via the shared IPFS gateway.
///
/// Deliberately still gateway-only, unlike post media. Avatars are public,
/// content-addressed, and tens of kilobytes — the failure this app was hitting is
/// specific to large cold blobs (a 19 MB post CID cut off mid-body three times in
/// a row, while small CIDs on the same station returned in about a second). Most
/// avatars on screen also belong to stations the user only follows and is not
/// paired to, so a station-first path would not apply to them anyway. Routing
/// them would mean plumbing an owning-station uid through `AvatarView` and its
/// nine call sites — several of which (pending followers, follow previews) have
/// no station context at all — to speed up a payload that was never the problem.
struct RemoteImage<Placeholder: View>: View {
    let cid: String?
    @ViewBuilder var placeholder: () -> Placeholder

    @Environment(AppEnvironment.self) private var env
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
            } else {
                placeholder()
            }
        }
        .task(id: cid) { await load() }
    }

    private func load() async {
        guard let cid, !cid.isEmpty else { image = nil; return }
        if let cached = PublicImageCache.shared.image(for: cid) { image = cached; return }
        if let data = try? await env.gateway.fetch(cid: cid), let img = UIImage(data: data) {
            PublicImageCache.shared.store(img, for: cid)
            image = img
        }
    }
}
