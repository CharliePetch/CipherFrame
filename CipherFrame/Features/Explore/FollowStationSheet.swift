import SwiftUI

/// Scan a station's QR code — or paste the link out of one — see whose station it
/// is, then decide.
///
/// Following is deliberately not automatic on a successful scan. A QR code is
/// something a stranger can hand you, and a follow request announces this
/// device's public keys to whoever is on the other end, so the identity goes on
/// screen first and nothing leaves until the confirm button is pressed.
struct FollowStationSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var vm: FollowStationViewModel?
    @State private var showScanner = false

    var body: some View {
        NavigationStack {
            Group {
                if let vm {
                    switch vm.phase {
                    case .input:
                        inputForm(vm)
                    case .resolving:
                        resolvingState
                    case .preview(let preview):
                        previewState(vm, preview)
                    case .sent(let preview):
                        sentState(preview)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Present on every phase, including while resolving: a lookup that
                // is taking its time must still be walkable-away-from.
                ToolbarItem(placement: .topBarLeading) {
                    Button(isSent ? "Done" : "Cancel") { dismiss() }
                }
            }
            .sheet(isPresented: $showScanner) {
                QRScannerSheet { scanned in
                    Task { await vm?.lookUp(scanned, from: .scanned) }
                }
            }
            .task { if vm == nil { vm = FollowStationViewModel(env: env) } }
        }
    }

    private var navigationTitle: String {
        switch vm?.phase {
        case .resolving: return "Looking up"
        case .preview: return "Is this them?"
        case .sent: return "Request sent"
        default: return "Follow a station"
        }
    }

    private var isSent: Bool {
        if case .sent = vm?.phase { return true }
        return false
    }

    // MARK: - Input

    private func inputForm(_ vm: FollowStationViewModel) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 10) {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.system(size: 44))
                        .foregroundStyle(CipherTheme.accent)
                    // No heading here — the navigation bar already says "Follow a
                    // station"; repeating it under the icon just pushes the two
                    // controls down the screen.
                    Text("Scan someone's Cipher Station code, or paste the link from one. Either way you'll see whose station it is before anything is sent.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 12)

                Button { showScanner = true } label: {
                    Label("Scan a QR code", systemImage: "camera.viewfinder")
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                }
                .buttonStyle(.borderedProminent)

                dividerLabel("or paste a link")

                VStack(spacing: 10) {
                    TextField("https://k51….ipns.dweb.link", text: Binding(
                        get: { vm.link }, set: { vm.link = $0 }))
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .onSubmit { Task { await vm.lookUp(vm.link, from: .typed) } }

                    Button {
                        Task { await vm.lookUp(vm.link, from: .typed) }
                    } label: {
                        Text("Look up station")
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                    }
                    .buttonStyle(.bordered)
                    .disabled(vm.link.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                if let error = vm.error { errorText(error) }

                Text("A station's link is its permanent IPNS name — unlike its tunnel address, it doesn't change when the station restarts.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)

                Spacer(minLength: 0)
            }
            .padding(20)
        }
    }

    // MARK: - Resolving

    private var resolvingState: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("Looking up this station")
                .font(.headline)
            Text("Reading the signed record it publishes, then checking whether the address inside it answers.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Preview

    private func previewState(_ vm: FollowStationViewModel,
                              _ preview: FollowStationViewModel.StationPreview) -> some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 10) {
                    AvatarView(avatarCid: preview.clientProfile?.avatarCid,
                               name: preview.displayName,
                               size: 96,
                               ringed: true)
                        .padding(.top, 8)

                    Text(preview.displayName)
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)

                    if let handle = preview.clientProfile?.handle {
                        Text(handle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    if let bio = preview.clientProfile?.bio, !bio.isEmpty {
                        Text(bio)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                    }

                    if preview.clientProfile == nil {
                        Text("This station publishes no CipherFrame profile, so there's no name or photo to go on — only the identity below.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }

                identityCard(preview)

                if !preview.isReachable { unreachableNotice(preview) }

                actions(vm, preview)
            }
            .padding(20)
        }
    }

    /// The durable facts, for when the name and photo aren't enough (or aren't
    /// there): a uid nobody else can claim, and the host it currently answers on.
    private func identityCard(_ preview: FollowStationViewModel.StationPreview) -> some View {
        VStack(spacing: 10) {
            identityRow("Station ID", preview.shortUid, monospaced: true)
            Divider()
            identityRow("Address", preview.endpointHost, monospaced: false)
            if preview.clientProfile?.isPrivate == true {
                Divider()
                identityRow("Account", "Private — they approve followers", monospaced: false)
            }
        }
        .padding(14)
        .background(CipherTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 12))
    }

    private func identityRow(_ label: String, _ value: String, monospaced: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .font(monospaced ? .system(.caption, design: .monospaced) : .caption)
                .multilineTextAlignment(.trailing)
        }
    }

    private func unreachableNotice(_ preview: FollowStationViewModel.StationPreview) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Found it, but it isn't answering", systemImage: "exclamationmark.triangle")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CipherTheme.danger)
            Text("The record above is real and signed, but \(preview.endpointHost) didn't respond. A station's address changes whenever its tunnel restarts and the record can lag a few minutes behind. A follow request sent now wouldn't reach them.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .overlay {
            RoundedRectangle(cornerRadius: 12).stroke(CipherTheme.border, lineWidth: 1)
        }
    }

    @ViewBuilder
    private func actions(_ vm: FollowStationViewModel,
                         _ preview: FollowStationViewModel.StationPreview) -> some View {
        if preview.isOwnStation {
            noticeRow(icon: "person.crop.circle", text: "This is your own station's code.")
            doneButton

        } else if preview.alreadyFollowing {
            noticeRow(icon: "checkmark.circle.fill", text: "You already follow this station — there's nothing to send.")
            doneButton

        } else if !preview.isReachable {
            Button {
                // The name has already been parsed, so this can't fail as a bad
                // link; .typed only picks the wording of a parse error.
                Task { await vm.lookUp(preview.ipnsName, from: .typed) }
            } label: {
                Text("Try again")
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
            }
            .buttonStyle(.borderedProminent)

            cancelButton

        } else {
            // Disclosure sits directly above the button that does the thing, in
            // the same plain language the station's pairing disclosure uses.
            Text("Worth knowing: this hands them your station ID, this device's public keys and your station's IPNS address — enough to identify you and to encrypt to you. It sits in their follow requests until they approve or reject it, and unfollowing later doesn't unsend it.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                Task { await vm.sendFollowRequest(to: preview) }
            } label: {
                Group {
                    if vm.isSending {
                        HStack(spacing: 8) {
                            ProgressView().tint(.white)
                            Text("Sending…")
                        }
                    } else {
                        Text("Send follow request")
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 46)
            }
            .buttonStyle(.borderedProminent)
            .disabled(vm.isSending)

            cancelButton
        }

        if let error = vm.error { errorText(error) }
    }

    // MARK: - Sent

    private func sentState(_ preview: FollowStationViewModel.StationPreview) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 48))
                .foregroundStyle(CipherTheme.accent)

            Text("Follow request sent")
                .font(.title3.weight(.semibold))

            Text("It's with \(preview.displayName) now. Their photos reach your feed once they approve it — until then you'll see nothing from them.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button {
                dismiss()
            } label: {
                Text("Done")
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 8)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    // MARK: - Primitives

    private var doneButton: some View {
        Button { dismiss() } label: {
            Text("Done").frame(maxWidth: .infinity).frame(height: 46)
        }
        .buttonStyle(.bordered)
    }

    private var cancelButton: some View {
        Button { dismiss() } label: {
            Text("Cancel").frame(maxWidth: .infinity).frame(height: 46)
        }
        .buttonStyle(.bordered)
    }

    private func noticeRow(icon: String, text: String) -> some View {
        Label(text, systemImage: icon)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func errorText(_ message: String) -> some View {
        Text(message)
            .font(.footnote)
            .foregroundStyle(CipherTheme.danger)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dividerLabel(_ text: String) -> some View {
        HStack(spacing: 10) {
            Rectangle().fill(CipherTheme.separator).frame(height: 1)
            Text(text).font(.caption).foregroundStyle(.secondary)
            Rectangle().fill(CipherTheme.separator).frame(height: 1)
        }
    }
}
