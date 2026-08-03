import SwiftUI

/// Step 2 — edit. For images this is the Kodachrome filter screen with a live
/// preview and a horizontal strip of per-filter thumbnails. For videos it shows
/// a looping muted preview (filters are skipped).
struct ComposerEditStep: View {
    @Bindable var model: ComposerViewModel

    var body: some View {
        VStack(spacing: 0) {
            preview
                .frame(maxWidth: .infinity)
                .frame(maxHeight: .infinity)
                .background(Color.black)

            if case .image = model.source {
                filterStrip
                    .padding(.vertical, 12)
                    .background(CipherTheme.secondaryBackground)
            }
        }
        .navigationTitle("Edit")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Next") { model.path.append(.caption) }
                    .fontWeight(.semibold)
            }
        }
    }

    // MARK: - Preview

    @ViewBuilder
    private var preview: some View {
        switch model.source {
        case .image:
            if let image = model.previewImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                ProgressView().tint(.white)
            }
        case .video(let url):
            LoopingVideoPlayerView(url: url)
        case .none:
            Color.black
        }
    }

    // MARK: - Filter strip

    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(model.presets) { preset in
                    filterThumb(preset)
                }
            }
            .padding(.horizontal, 14)
        }
    }

    private func filterThumb(_ preset: FilterPreset) -> some View {
        let isSelected = model.selectedPreset == preset
        return Button {
            model.selectPreset(preset)
        } label: {
            VStack(spacing: 6) {
                Group {
                    if let thumb = model.thumbnails[preset.name] {
                        Image(uiImage: thumb)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Rectangle().fill(Color.gray.opacity(0.25))
                    }
                }
                .frame(width: 68, height: 68)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(isSelected ? CipherTheme.accentBright : Color.clear, lineWidth: 2.5)
                )

                Text(preset.name)
                    .font(.caption2)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? CipherTheme.accentBright : .secondary)
                    .lineLimit(1)
                    .frame(width: 72)
            }
        }
        .buttonStyle(.plain)
    }
}
