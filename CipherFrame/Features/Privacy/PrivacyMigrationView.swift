import SwiftUI

/// Account privacy control. Flipping public → private asks the station to
/// re-encrypt every public post into per-follower envelopes; flipping back
/// re-publishes them as plaintext. The IPFS retraction caveat is surfaced.
struct PrivacyMigrationView: View {
    let clientProfile: CipherClientProfile?
    var onChanged: () async -> Void

    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var running = false
    @State private var result: PrivacyFlipResponse?
    @State private var error: String?

    private var isPrivate: Bool { clientProfile?.isPrivate == true }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    statusCard

                    if let result {
                        resultCard(result)
                    } else {
                        explanation
                        caveat
                    }
                }
                .padding(20)
            }
            .navigationTitle("Account Privacy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(result == nil ? "Cancel" : "Done") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) { if result == nil { actionBar } }
        }
    }

    private var statusCard: some View {
        HStack(spacing: 14) {
            Image(systemName: isPrivate ? "lock.fill" : "globe")
                .font(.title)
                .foregroundStyle(isPrivate ? CipherTheme.accent : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(isPrivate ? "Your account is Private" : "Your account is Public")
                    .font(.headline)
                Text(isPrivate
                     ? "New posts go to approved followers, encrypted end-to-end."
                     : "New posts are readable by anyone on IPFS.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(CipherTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 14))
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(isPrivate ? "Switch to Public" : "Switch to Private").font(.headline)
            if isPrivate {
                bullet("globe", "Every encrypted post is decrypted and re-published as plaintext.")
                bullet("person.3", "Anyone will be able to read your posts, no key required.")
                bullet("arrow.triangle.2.circlepath", "New posts will default to Public.")
            } else {
                bullet("lock.rotation", "Each public post is re-encrypted into per-follower envelopes (ML-KEM-768).")
                bullet("trash", "The old public copies are unpinned from your station.")
                bullet("checkmark.shield", "New posts will default to followers-only.")
            }
        }
    }

    private var caveat: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Best-effort, going forward", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
            Text("IPFS unpinning only drops copies on your station. Anything already fetched and cached by other peers can't be retracted. Your manifest (post count, CIDs, audience) is also published unencrypted. Privacy protects future access, not past exposure.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(14)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
    }

    private func resultCard(_ r: PrivacyFlipResponse) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Now \(r.accountPrivacy.capitalized)", systemImage: "checkmark.circle.fill")
                .font(.headline).foregroundStyle(.green)
            Text("\(r.migratedCount) post\(r.migratedCount == 1 ? "" : "s") migrated.")
                .font(.subheadline)
            let failures = r.migrated.filter { $0.status != "ok" }
            if !failures.isEmpty {
                Text("\(failures.count) could not be migrated:").font(.footnote.weight(.semibold))
                ForEach(failures) { f in
                    Text("• \(String(f.oldCid.prefix(12)))… — \(f.error ?? f.status)")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(CipherTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 14))
    }

    private var actionBar: some View {
        VStack(spacing: 8) {
            if let error {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            Button {
                Task { await flip() }
            } label: {
                Group {
                    if running {
                        HStack(spacing: 8) { ProgressView().tint(.white); Text("Migrating…") }
                    } else {
                        Text(isPrivate ? "Make Public" : "Make Private")
                    }
                }
                .frame(maxWidth: .infinity).frame(height: 48)
            }
            .buttonStyle(.borderedProminent)
            .tint(isPrivate ? .secondary : CipherTheme.accent)
            .disabled(running)
        }
        .padding(16)
        .background(.ultraThinMaterial)
    }

    private func bullet(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(CipherTheme.accent).frame(width: 22)
            Text(text).font(.subheadline)
        }
    }

    private func flip() async {
        running = true
        error = nil
        defer { running = false }
        do {
            let mode = isPrivate ? "public" : "private"
            result = try await env.api.flipPrivacy(mode: mode, audienceMode: "all")
            await env.refreshOwnProfile()
            await onChanged()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
