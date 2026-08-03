import SwiftUI

/// Step 3 — caption + audience + share. Shows a thumbnail of the media, a
/// multiline caption field, an audience picker, the Close-Friends multi-select,
/// and the Share button that drives the upload.
struct ComposerCaptionStep: View {
    @Environment(AppEnvironment.self) private var env
    @Bindable var model: ComposerViewModel

    /// Called after a successful post so the flow can dismiss.
    var onPosted: () -> Void

    @FocusState private var captionFocused: Bool

    var body: some View {
        ZStack {
            Form {
                captionSection
                audienceSection
                if model.audience == .closeFriends {
                    closeFriendsSection
                }
                if let error = model.uploadError {
                    Section { errorRow(error) }
                }
            }
            .scrollDismissesKeyboard(.interactively)

            if model.isUploading {
                uploadOverlay
            }
        }
        .navigationTitle("New Post")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Share") { share() }
                    .fontWeight(.semibold)
                    .disabled(!model.canShare)
            }
        }
        .task {
            if model.audience == .closeFriends {
                await model.loadFollowersIfNeeded(api: env.api)
            }
        }
    }

    // MARK: - Caption

    private var captionSection: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                mediaThumbnail
                TextField("Write a caption…", text: $model.caption, axis: .vertical)
                    .lineLimit(3...8)
                    .focused($captionFocused)
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private var mediaThumbnail: some View {
        Group {
            switch model.source {
            case .image:
                if let image = model.previewImage {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Color.gray.opacity(0.2)
                }
            case .video(let url):
                LoopingVideoPlayerView(url: url)
            case .none:
                Color.gray.opacity(0.2)
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - Audience

    private var audienceSection: some View {
        Section {
            ForEach(ComposerAudience.allCases) { option in
                Button {
                    selectAudience(option)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: option.systemImage)
                            .foregroundStyle(CipherTheme.accent)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.title).foregroundStyle(.primary)
                            Text(option.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.audience == option {
                            Image(systemName: "checkmark")
                                .foregroundStyle(CipherTheme.accentBright)
                                .fontWeight(.semibold)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("Audience")
        } footer: {
            if model.audience == .publicPost {
                Label(
                    "Public posts are unencrypted and permanent. Anyone can view them and they cannot be made private later.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }
        }
    }

    private func selectAudience(_ option: ComposerAudience) {
        model.audience = option
        if option == .closeFriends {
            Task { await model.loadFollowersIfNeeded(api: env.api) }
        }
    }

    // MARK: - Close Friends

    private var closeFriendsSection: some View {
        Section {
            if model.isLoadingFollowers {
                HStack { ProgressView(); Text("Loading followers…").foregroundStyle(.secondary) }
            } else if let error = model.followersError {
                errorRow(error)
            } else if model.followers.isEmpty {
                Text("You don't have any followers yet.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.followers) { follower in
                    Button {
                        toggle(follower)
                    } label: {
                        HStack {
                            Text(follower.displayName)
                                .foregroundStyle(.primary)
                            Spacer()
                            if model.selectedFollowerUids.contains(follower.uid) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(CipherTheme.accentBright)
                            } else {
                                Image(systemName: "circle")
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text("Select close friends")
        } footer: {
            if !model.followers.isEmpty {
                Text("\(model.selectedFollowerUids.count) selected")
            }
        }
    }

    private func toggle(_ follower: CipherFollower) {
        if model.selectedFollowerUids.contains(follower.uid) {
            model.selectedFollowerUids.remove(follower.uid)
        } else {
            model.selectedFollowerUids.insert(follower.uid)
        }
    }

    // MARK: - Error + overlay

    private func errorRow(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle.fill")
            .font(.callout)
            .foregroundStyle(.red)
    }

    private var uploadOverlay: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView().controlSize(.large).tint(.white)
                Text("Posting…")
                    .font(.headline)
                    .foregroundStyle(.white)
            }
            .padding(28)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    // MARK: - Share

    private func share() {
        captionFocused = false
        Task {
            let ok = await model.publish(api: env.api)
            if ok { onPosted() }
        }
    }
}
