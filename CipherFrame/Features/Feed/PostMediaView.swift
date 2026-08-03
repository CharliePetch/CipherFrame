import SwiftUI
import AVKit

/// Renders a post's media: a decrypted image, or a video poster with a play
/// overlay that opens a full-screen player.
struct PostMediaView: View {
    let item: FeedItem
    @Environment(AppEnvironment.self) private var env

    @State private var image: UIImage?
    @State private var loading = true
    @State private var showPlayer = false

    var body: some View {
        // The square is defined by a *flexible* Color, and the media rides in an
        // .overlay — overlay content is sized by its parent and can never grow it.
        // The media itself must not be a layout child: `scaledToFill` reports a
        // size larger than the proposal, and `.clipped()` only clips drawing, not
        // layout. When this view was a ZStack containing the image, that oversized
        // width propagated up through FeedPostCell to the feed's LazyVStack, which
        // centred the too-wide cell and pushed the author name off the left edge —
        // by a different amount per photo, since it depended on the aspect ratio.
        // This mirrors ProfileGridCell in PostGridView, which gets it right.
        Color.clear
            .aspectRatio(aspectRatio, contentMode: .fit)
            .background(CipherTheme.secondaryBackground)
            .overlay { media }
            .clipped()
            .contentShape(Rectangle())
        .onTapGesture { if item.kind == .video { showPlayer = true } }
        .task(id: item.id) { await loadImageIfNeeded() }
        .fullScreenCover(isPresented: $showPlayer) {
            VideoPlayerScreen(item: item)
        }
    }

    /// Width ÷ height for the post's frame.
    ///
    /// Nothing is cropped on the way in: the composer JPEG-encodes the filter's
    /// full extent and records the true pixel dimensions, so a landscape photo
    /// is stored landscape and the feed can show it that way. Because the frame
    /// then matches the image, the `scaledToFill` below has nothing to trim.
    ///
    /// Clamped to the range Instagram settled on (4:5 tall … 1.91:1 wide) so one
    /// panorama or a full-length screenshot can't take over the whole feed;
    /// anything outside it is centre-cropped to the nearest bound, which is the
    /// only place cropping happens at all. Posts with no recorded dimensions —
    /// anything uploaded before this, and videos posted before the composer
    /// started recording them — fall back to the previous square.
    private var aspectRatio: CGFloat {
        guard let w = item.metadata.width, let h = item.metadata.height,
              w > 0, h > 0 else { return 1 }
        return min(max(CGFloat(w) / CGFloat(h), 4.0 / 5.0), 1.91)
    }

    @ViewBuilder
    private var media: some View {
        switch item.kind {
        case .image:
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if loading {
                ProgressView()
            } else {
                lockedPlaceholder
            }

        case .video:
            ZStack {
                if let poster = item.metadata.posterData, let ui = UIImage(data: poster) {
                    Image(uiImage: ui).resizable().scaledToFill()
                } else if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Rectangle().fill(.black)
                }
                playButton
            }
        }
    }

    private var playButton: some View {
        Image(systemName: "play.circle.fill")
            .font(.system(size: 56))
            .foregroundStyle(.white.opacity(0.9))
            .shadow(radius: 6)
    }

    private var lockedPlaceholder: some View {
        VStack(spacing: 6) {
            Image(systemName: "lock.fill").font(.title2)
            Text("Can't decrypt").font(.caption)
        }
        .foregroundStyle(.secondary)
    }

    private func loadImageIfNeeded() async {
        // Videos display their poster; only images proactively download media.
        guard item.kind == .image else { loading = false; return }
        loading = true
        image = await env.media.image(for: item)
        loading = false
    }
}

/// Full-screen AVPlayer for a (decrypted) post video.
struct VideoPlayerScreen: View {
    let item: FeedItem
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var player: AVPlayer?
    @State private var loading = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let player {
                VideoPlayer(player: player)
                    .ignoresSafeArea()
                    .onAppear { player.play() }
            } else if loading {
                ProgressView().tint(.white)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle)
                    Text("Couldn't load video").font(.subheadline)
                }
                .foregroundStyle(.white)
            }

            VStack {
                HStack {
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title)
                            .foregroundStyle(.white.opacity(0.85))
                            .padding()
                    }
                }
                Spacer()
            }
        }
        .task {
            if let url = await env.media.videoFileURL(for: item) {
                player = AVPlayer(url: url)
            }
            loading = false
        }
        .onDisappear { player?.pause() }
    }
}
