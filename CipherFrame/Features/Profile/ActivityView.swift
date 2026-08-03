import SwiftUI

/// Activity = inbound follow requests awaiting approval (the protocol's only
/// notification surface today).
struct ActivityView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var vm: StationAdminViewModel?

    var body: some View {
        NavigationStack {
            Group {
                if let vm {
                    if vm.pending.isEmpty {
                        ContentUnavailableView("No new activity",
                                               systemImage: "heart",
                                               description: Text("Follow requests will show up here."))
                    } else {
                        List(vm.pending) { entry in
                            HStack(spacing: 10) {
                                AvatarView(avatarCid: nil, name: entry.displayName, size: 42)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(entry.displayName).font(.subheadline.weight(.semibold))
                                    Text("requested to follow you").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if vm.busyId == entry.id {
                                    ProgressView()
                                } else {
                                    Button("Confirm") { Task { await vm.approve(entry) } }
                                        .buttonStyle(.borderedProminent).tint(CipherTheme.accent)
                                        .font(.caption)
                                    Button("Delete") { Task { await vm.reject(entry) } }
                                        .buttonStyle(.bordered)
                                        .font(.caption)
                                }
                            }
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Activity")
        }
        .task {
            if vm == nil { vm = StationAdminViewModel(env: env) }
            await vm?.load()
        }
    }
}
