import SwiftUI

struct StationAdminView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var vm: StationAdminViewModel?

    var body: some View {
        List {
            if let vm {
                Section("Requests") {
                    if vm.pending.isEmpty {
                        Text("No pending requests").foregroundStyle(.secondary)
                    }
                    ForEach(vm.pending) { entry in
                        pendingRow(entry, vm: vm)
                    }
                }
                Section("Approved followers") {
                    if vm.approvedFollowers.isEmpty {
                        Text("No followers yet").foregroundStyle(.secondary)
                    }
                    ForEach(vm.approvedFollowers) { follower in
                        HStack {
                            AvatarView(avatarCid: nil, name: follower.displayName, size: 34)
                            Text(follower.displayName).font(.subheadline)
                            Spacer()
                            Button(role: .destructive) {
                                Task { await vm.revoke(follower) }
                            } label: { Text("Remove").font(.caption) }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                if let err = vm.error {
                    Section { Text(err).foregroundStyle(.red).font(.footnote) }
                }
            }
        }
        .navigationTitle("Followers")
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if vm?.isLoading == true { ProgressView() } }
        .task {
            if vm == nil { vm = StationAdminViewModel(env: env) }
            await vm?.load()
        }
        .refreshable { await vm?.load() }
    }

    private func pendingRow(_ entry: PendingFollowerEntry, vm: StationAdminViewModel) -> some View {
        HStack(spacing: 10) {
            AvatarView(avatarCid: nil, name: entry.displayName, size: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.displayName).font(.subheadline.weight(.medium))
                Text("device \(String(entry.deviceUid.prefix(8)))").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            if vm.busyId == entry.id {
                ProgressView()
            } else {
                Button { Task { await vm.approve(entry) } } label: {
                    Text("Approve").font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(CipherTheme.accent)
                Button(role: .destructive) { Task { await vm.reject(entry) } } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.bordered)
            }
        }
    }
}
