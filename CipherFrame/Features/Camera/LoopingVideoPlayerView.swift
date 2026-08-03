import SwiftUI
import AVFoundation

/// A muted, auto-looping video preview backed by `AVPlayerLayer`. Used in the
/// composer to show the picked clip before posting. Looping is driven by an
/// `AVPlayerLooper` over an `AVQueuePlayer`.
@MainActor
struct LoopingVideoPlayerView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView()
        view.configure(with: url)
        return view
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        uiView.configure(with: url)
    }

    static func dismantleUIView(_ uiView: PlayerContainerView, coordinator: ()) {
        uiView.teardown()
    }

    /// A UIView whose backing layer is an `AVPlayerLayer`, keeping a strong
    /// reference to the player + looper for the lifetime of the view.
    final class PlayerContainerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        private var player: AVQueuePlayer?
        private var looper: AVPlayerLooper?
        private var currentURL: URL?

        private var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

        func configure(with url: URL) {
            guard currentURL != url else {
                player?.play()
                return
            }
            currentURL = url

            let item = AVPlayerItem(url: url)
            let queue = AVQueuePlayer()
            queue.isMuted = true
            queue.actionAtItemEnd = .advance
            looper = AVPlayerLooper(player: queue, templateItem: item)

            playerLayer.player = queue
            playerLayer.videoGravity = .resizeAspect
            self.player = queue
            queue.play()
        }

        func teardown() {
            player?.pause()
            player = nil
            looper = nil
            playerLayer.player = nil
            currentURL = nil
        }
    }
}
