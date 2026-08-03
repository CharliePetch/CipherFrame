import SwiftUI

/// The Instagram-style post composer, presented via `.fullScreenCover`.
///
/// Drives a multi-step `NavigationStack`:
///   1. Pick   — choose Library or Camera (`ComposerPickStep`)
///   2. Edit   — Kodachrome filters for images / looping preview for video (`ComposerEditStep`)
///   3. Caption — caption + audience + share (`ComposerCaptionStep`)
///
/// Calls `onFinish(false)` on cancel and `onFinish(true)` after a post lands.
struct ComposerFlowView: View {
    /// Called on dismiss; `true` if a post was published.
    var onFinish: (Bool) -> Void

    @Environment(AppEnvironment.self) private var env
    @State private var model = ComposerViewModel()

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.path) {
            ComposerPickStep(model: model)
                .navigationTitle("New Post")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { onFinish(false) }
                    }
                }
                .navigationDestination(for: ComposerStep.self) { step in
                    switch step {
                    case .edit:
                        ComposerEditStep(model: model)
                    case .caption:
                        ComposerCaptionStep(model: model) {
                            onFinish(true)
                        }
                    }
                }
        }
        .task {
            // Seed audience from the owner's default; refresh the profile first
            // if we don't have it yet.
            if env.myProfile == nil {
                await env.refreshOwnProfile()
            }
            model.applyDefaultAudience(from: env.myClientProfile?.defaultAudienceMode)
        }
    }
}
