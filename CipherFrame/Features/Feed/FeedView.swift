import SwiftUI

struct FeedView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var vm: FeedViewModel?
    @State private var route: FeedAuthor?

    var body: some View {
        NavigationStack {
            Group {
                if let vm {
                    feedContent(vm)
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("CipherFrame")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // .principal, not .topBarLeading: the leading slot is sized for a
                // button, so the wordmark was truncating to "C…" inside the iOS 26
                // toolbar capsule. A principal item replaces the title view, so the
                // navigationTitle above stays for back-button labels only.
                ToolbarItem(placement: .principal) {
                    Text("CipherFrame")
                        .font(.system(.title2, design: .rounded).weight(.bold))
                        .foregroundStyle(CipherTheme.accent)
                }
            }
            .navigationDestination(item: $route) { author in
                ProfileView(targetUid: author.uid)
            }
        }
        .task {
            if vm == nil {
                let model = FeedViewModel(env: env)
                vm = model
                await model.load()
            }
        }
    }

    @ViewBuilder
    private func feedContent(_ vm: FeedViewModel) -> some View {
        if vm.isLoading && !vm.hasLoadedOnce {
            VStack(spacing: 12) {
                ProgressView()
                Text("Gathering posts from your stations…")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } else if vm.items.isEmpty {
            emptyState
        } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(vm.items) { item in
                        FeedPostCell(item: item) { author in route = author }
                        Divider()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .refreshable { await vm.load() }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "circle.hexagongrid.circle")
                .font(.system(size: 56))
                .foregroundStyle(CipherTheme.accent)
            Text("Your feed is empty")
                .font(.headline)
            Text("Post something, or find people to follow in Explore.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            if let vm { Button("Refresh") { Task { await vm.load() } }.buttonStyle(.bordered) }
        }
    }
}
