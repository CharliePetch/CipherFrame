import SwiftUI
import UIKit
import UniformTypeIdentifiers
import AVFoundation

/// `UIImagePickerController` (camera source) wrapped for SwiftUI. Captures
/// either a photo or a movie (up to 60s) and returns it as `PickedMedia`.
///
/// Always check `CameraCaptureView.isAvailable` before presenting — the camera
/// source is unavailable on the simulator and disabled hardware.
@MainActor
struct CameraCaptureView: UIViewControllerRepresentable {
    /// Called with the captured media, or nil if the user cancelled.
    let onComplete: (PickedMedia?) -> Void

    /// True only when a camera is actually present (false on simulator).
    static var isAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.delegate = context.coordinator
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            picker.sourceType = .camera
            picker.cameraCaptureMode = .photo   // user can toggle to video in-UI
        } else {
            // Defensive fallback; callers should gate on isAvailable.
            picker.sourceType = .photoLibrary
        }
        picker.mediaTypes = [UTType.image.identifier, UTType.movie.identifier]
        picker.videoMaximumDuration = 60
        picker.videoQuality = .typeHigh
        picker.allowsEditing = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onComplete: onComplete) }

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        private let onComplete: (PickedMedia?) -> Void

        init(onComplete: @escaping (PickedMedia?) -> Void) {
            self.onComplete = onComplete
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onComplete(nil)
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            // Movie?
            if let mediaType = info[.mediaType] as? String,
               mediaType == UTType.movie.identifier,
               let url = info[.mediaURL] as? URL {
                onComplete(.video(copyToOwnedTemp(url)))
                return
            }
            // Photo
            if let image = (info[.originalImage] as? UIImage) {
                onComplete(.image(image))
                return
            }
            onComplete(nil)
        }

        /// The camera writes movies to a temp path that may be reclaimed; copy it
        /// to a location we own so the composer can read its bytes later.
        private func copyToOwnedTemp(_ url: URL) -> URL {
            let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("cipher_capture_\(UUID().uuidString).\(ext)")
            do {
                if FileManager.default.fileExists(atPath: dest.path) {
                    try FileManager.default.removeItem(at: dest)
                }
                try FileManager.default.copyItem(at: url, to: dest)
                return dest
            } catch {
                // Fall back to the original URL if the copy fails; it usually
                // survives long enough to read immediately afterwards.
                return url
            }
        }
    }
}
