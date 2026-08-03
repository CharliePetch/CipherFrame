import SwiftUI

struct ExploreView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var vm: ExploreViewModel?
    @State private var route: ProfileRoute?
    @State private var showFollowSheet = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    searchField

                    if let vm {
                        if vm.searching {
                            ProgressView().frame(maxWidth: .infinity)
                        }
                        if let err = vm.error {
                            Text(err).font(.subheadline).foregroundStyle(.secondary)
                        }
                        if let result = vm.result {
                            resultCard(result)
                        }
                        if !vm.following.isEmpty {
                            followingSection(vm.following)
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("Explore")
            .navigationDestination(item: $route) { r in
                ProfileView(targetUid: r.uid, endpoint: r.endpoint)
            }
            // A follow that happened in the sheet changes this list, and the
            // sheet deliberately doesn't reach back into this screen.
            .sheet(isPresented: $showFollowSheet, onDismiss: { Task { await vm?.loadFollowing() } }) {
                FollowStationSheet()
            }
        }
        .task {
            if vm == nil { vm = ExploreViewModel(env: env) }
            await vm?.loadFollowing()
        }
    }

    private var searchField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Find a station").font(.headline)
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("station address (https://…)", text: Binding(
                    get: { vm?.query ?? "" }, set: { vm?.query = $0 }))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .onSubmit { Task { await vm?.search() } }
                if !(vm?.query.isEmpty ?? true) {
                    Button { vm?.query = ""; vm?.result = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .foregroundStyle(.secondary)
                }
            }
            .padding(10)
            .background(CipherTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 10))
            Text("Enter another person's Cipher Station station address to view and follow them.")
                .font(.caption).foregroundStyle(.secondary)

            // The other way in, next to the address field because this is the
            // find-people surface. A station's address is a tunnel URL that
            // changes on restart; its QR code carries the permanent IPNS name.
            Button { showFollowSheet = true } label: {
                Label("Scan a QR code", systemImage: "qrcode.viewfinder")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
            }
            .buttonStyle(.bordered)
            .tint(CipherTheme.accent)
            .padding(.top, 2)

            Text("Or paste the link from someone's code — either way you see who it is before anything is sent.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func resultCard(_ profile: StationProfile) -> some View {
        Button {
            route = ProfileRoute(uid: profile.uid, endpoint: profile.endpoint)
        } label: {
            let cp = vm?.resultClientProfile
            let name = cp?.bestName(fallbackUid: profile.uid) ?? profile.shortUid
            HStack(spacing: 12) {
                AvatarView(avatarCid: cp?.avatarCid, name: name, size: 52, ringed: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.subheadline.weight(.semibold))
                    if let handle = cp?.handle {
                        Text(handle).font(.caption).foregroundStyle(.secondary)
                    }
                    if let bio = cp?.bio, !bio.isEmpty {
                        Text(bio).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(CipherTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private func followingSection(_ following: [FollowingStation]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Following").font(.headline)
            ForEach(following) { entry in
                Button {
                    route = ProfileRoute(uid: entry.uid, endpoint: entry.endpoint)
                } label: {
                    HStack(spacing: 12) {
                        AvatarView(avatarCid: nil, name: entry.uid, size: 40)
                        Text(shortUid(entry.uid)).font(.subheadline)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func shortUid(_ uid: String) -> String {
        uid.count > 12 ? String(uid.prefix(8)) + "…" + String(uid.suffix(4)) : uid
    }
}

struct ProfileRoute: Identifiable, Hashable {
    let uid: String
    let endpoint: String?
    var id: String { uid }
}
