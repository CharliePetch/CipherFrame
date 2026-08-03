import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// The media a picker / camera hands back to the composer.
enum PickedMedia {
    case image(UIImage)
    case video(URL)   // a temp file URL we own and can read into Data
}

/// `PHPickerViewController` wrapped for SwiftUI. Lets the user pick a single
/// image **or** video from their library. Images come back as a `UIImage`;
/// videos are copied to a temp file we own so the flow can read their bytes.
@MainActor
struct PhotoLibraryPicker: UIViewControllerRepresentable {
    /// Called with the chosen media, or nil if the user cancelled.
    let onComplete: (PickedMedia?) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.selectionLimit = 1
        config.filter = .any(of: [.images, .videos])
        config.preferredAssetRepresentationMode = .current
        let controller = PHPickerViewController(configuration: config)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onComplete: onComplete) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let onComplete: (PickedMedia?) -> Void

        init(onComplete: @escaping (PickedMedia?) -> Void) {
            self.onComplete = onComplete
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard let result = results.first else {
                deliver(nil)
                return
            }
            let provider = result.itemProvider

            // Prefer video if a movie representation is available.
            if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                loadVideo(from: provider)
            } else if provider.canLoadObject(ofClass: UIImage.self) {
                loadImage(from: provider)
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                loadImage(from: provider)
            } else {
                deliver(nil)
            }
        }

        private func loadImage(from provider: NSItemProvider) {
            guard provider.canLoadObject(ofClass: UIImage.self) else {
                deliver(nil)
                return
            }
            provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
                let image = object as? UIImage
                if let image { self?.deliver(.image(image)) }
                else { self?.deliver(nil) }
            }
        }

        private func loadVideo(from provider: NSItemProvider) {
            // Copy the file representation into our own temp location, because the
            // URL the provider hands back is deleted as soon as the closure returns.
            provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { [weak self] url, _ in
                guard let self, let url else {
                    self?.deliver(nil)
                    return
                }
                let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension
                let dest = FileManager.default.temporaryDirectory
                    .appendingPathComponent("cipher_pick_\(UUID().uuidString).\(ext)")
                do {
                    if FileManager.default.fileExists(atPath: dest.path) {
                        try FileManager.default.removeItem(at: dest)
                    }
                    try FileManager.default.copyItem(at: url, to: dest)
                    self.deliver(.video(dest))
                } catch {
                    self.deliver(nil)
                }
            }
        }

        private func deliver(_ media: PickedMedia?) {
            DispatchQueue.main.async { [onComplete] in
                onComplete(media)
            }
        }
    }
}
