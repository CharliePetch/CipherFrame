import SwiftUI

struct ProfileView: View {
    var targetUid: String? = nil
    var endpoint: String? = nil

    @Environment(AppEnvironment.self) private var env
    @State private var vm: ProfileViewModel?
    @State private var showEdit = false
    @State private var showPrivacy = false
    @State private var showSettings = false
    @State private var detailIndex: Int?

    var body: some View {
        content
            .navigationTitle(vm?.clientProfile?.handle ?? vm?.profile?.shortUid ?? "Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if vm?.isOwn == true {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showSettings = true } label: { Image(systemName: "gearshape.fill") }
                    }
                }
            }
            .sheet(isPresented: $showEdit) {
                EditProfileView(clientProfile: vm?.clientProfile,
                                fallbackName: vm?.profile?.shortUid ?? "") { await vm?.load() }
            }
            .sheet(isPresented: $showPrivacy) {
                PrivacyMigrationView(clientProfile: vm?.clientProfile) { await vm?.load() }
            }
            .navigationDestination(isPresented: $showSettings) { SettingsView() }
            .fullScreenCover(item: Binding(get: { detailIndex.map { IndexBox(value: $0) } },
                                           set: { detailIndex = $0?.value })) { box in
                if let vm {
                    PostDetailView(items: vm.posts, startIndex: box.value)
                }
            }
            .task {
                if vm == nil {
                    let model = ProfileViewModel(env: env, targetUid: targetUid, endpoint: endpoint)
                    vm = model
                    await model.load()
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if let vm, let profile = vm.profile {
            ScrollView {
                VStack(spacing: 14) {
                    ProfileHeaderView(
                        profile: profile,
                        clientProfile: vm.clientProfile,
                        isOwn: vm.isOwn,
                        isFollowing: vm.isFollowing,
                        isBusy: vm.isBusy,
                        onEdit: { showEdit = true },
                        onPrivacy: { showPrivacy = true },
                        onFollowToggle: { Task { await vm.toggleFollow() } }
                    )
                    Divider()
                    PostGridView(items: vm.posts) { idx in detailIndex = idx }
                }
                .padding(.top, 8)
            }
            .refreshable { await vm.load() }
        } else if vm?.isLoading == true {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView("Profile unavailable",
                                   systemImage: "person.slash",
                                   description: Text(vm?.errorText ?? "Couldn't load this profile."))
        }
    }
}

/// Identifiable wrapper so an Int index can drive `.fullScreenCover(item:)`.
private struct IndexBox: Identifiable { let value: Int; var id: Int { value } }
