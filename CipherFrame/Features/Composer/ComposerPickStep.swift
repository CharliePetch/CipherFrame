import SwiftUI

/// Step 1 — choose a media source. Offers the photo library (images + videos)
/// and the camera (gated on availability). Picked media is handed to the model.
struct ComposerPickStep: View {
    @Bindable var model: ComposerViewModel

    @State private var showLibrary = false
    @State private var showCamera = false

    private var cameraAvailable: Bool { CameraCaptureView.isAvailable }

    var body: some View {
        VStack(spacing: 28) {
            Spacer(minLength: 0)

            VStack(spacing: 8) {
                Image(systemName: "camera.aperture")
                    .font(.system(size: 56, weight: .light))
                    .foregroundStyle(CipherTheme.ring)
                Text("Create a post")
                    .font(.title2.weight(.semibold))
                Text("Pick a photo or video to share.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
            }

            VStack(spacing: 14) {
                sourceButton(
                    title: "Library",
                    subtitle: "Photos & videos",
                    systemImage: "photo.on.rectangle.angled",
                    enabled: true
                ) { showLibrary = true }

                sourceButton(
                    title: "Camera",
                    subtitle: cameraAvailable ? "Take a photo or video" : "Unavailable on this device",
                    systemImage: "camera.fill",
                    enabled: cameraAvailable
                ) { showCamera = true }
            }
            .padding(.horizontal, 20)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $showLibrary) {
            PhotoLibraryPicker { media in
                showLibrary = false
                if let media { model.accept(media) }
            }
            .ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraCaptureView { media in
                showCamera = false
                if let media { model.accept(media) }
            }
            .ignoresSafeArea()
        }
    }

    private func sourceButton(title: String,
                              subtitle: String,
                              systemImage: String,
                              enabled: Bool,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: systemImage)
                    .font(.system(size: 24, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .foregroundStyle(enabled ? CipherTheme.accentBright : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .background(CipherTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.55)
    }
}
