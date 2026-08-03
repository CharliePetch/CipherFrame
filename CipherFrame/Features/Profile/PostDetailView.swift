import SwiftUI

/// Vertically-paged full post view, opened from a profile grid tap.
struct PostDetailView: View {
    let items: [FeedItem]
    let startIndex: Int
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Int = 0

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            FeedPostCell(item: item)
                                .id(index)
                            Divider()
                        }
                    }
                }
                .onAppear { proxy.scrollTo(startIndex, anchor: .top) }
            }
            .navigationTitle("Posts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
