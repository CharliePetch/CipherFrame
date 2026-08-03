import SwiftUI

/// 3-column square grid of a profile's posts (Instagram-style).
struct PostGridView: View {
    let items: [FeedItem]
    var onSelect: (Int) -> Void = { _ in }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        if items.isEmpty {
            ContentUnavailableView("No posts yet", systemImage: "square.grid.3x3")
                .padding(.top, 30)
        } else {
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    ProfileGridCell(item: item)
                        .onTapGesture { onSelect(index) }
                }
            }
        }
    }
}

private struct ProfileGridCell: View {
    let item: FeedItem
    @Environment(AppEnvironment.self) private var env
    @State private var image: UIImage?

    var body: some View {
        Color(uiColor: .secondarySystemBackground)
            .aspectRatio(1, contentMode: .fill)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    ProgressView()
                }
            }
            .overlay(alignment: .topTrailing) {
                if item.kind == .video {
                    Image(systemName: "play.fill")
                        .font(.caption).foregroundStyle(.white)
                        .padding(5)
                }
            }
            .clipped()
            .task(id: item.id) { await loadThumb() }
    }

    private func loadThumb() async {
        if item.kind == .video, let poster = item.metadata.posterData {
            image = UIImage(data: poster)
        } else {
            image = await env.media.image(for: item)
        }
    }
}
