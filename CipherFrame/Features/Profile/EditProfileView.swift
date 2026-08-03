import SwiftUI
import PhotosUI

struct EditProfileView: View {
    let clientProfile: CipherClientProfile?
    let fallbackName: String
    var onSaved: () async -> Void

    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var displayName: String
    @State private var username: String
    @State private var bio: String
    @State private var link: String

    @State private var avatarItem: PhotosPickerItem?
    @State private var newAvatar: UIImage?
    @State private var avatarCid: String?

    @State private var saving = false
    @State private var error: String?

    init(clientProfile: CipherClientProfile?, fallbackName: String, onSaved: @escaping () async -> Void) {
        self.clientProfile = clientProfile
        self.fallbackName = fallbackName
        self.onSaved = onSaved
        _displayName = State(initialValue: clientProfile?.displayName ?? "")
        _username = State(initialValue: clientProfile?.username ?? "")
        _bio = State(initialValue: clientProfile?.bio ?? "")
        _link = State(initialValue: clientProfile?.link ?? "")
        _avatarCid = State(initialValue: clientProfile?.avatarCid)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Spacer()
                        PhotosPicker(selection: $avatarItem, matching: .images) {
                            ZStack(alignment: .bottomTrailing) {
                                Group {
                                    if let newAvatar {
                                        Image(uiImage: newAvatar).resizable().scaledToFill()
                                    } else {
                                        AvatarView(avatarCid: avatarCid, name: displayName.isEmpty ? fallbackName : displayName, size: 96)
                                    }
                                }
                                .frame(width: 96, height: 96)
                                .clipShape(Circle())
                                Image(systemName: "pencil.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(CipherTheme.accent)
                                    .background(Circle().fill(.background))
                            }
                        }
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }

                Section("Profile") {
                    LabeledTextField(title: "Name", text: $displayName, placeholder: "Your name")
                    LabeledTextField(title: "Username", text: $username, placeholder: "username", autocaps: false)
                    VStack(alignment: .leading) {
                        Text("Bio").font(.caption).foregroundStyle(.secondary)
                        TextField("Bio", text: $bio, axis: .vertical).lineLimit(3...5)
                    }
                    LabeledTextField(title: "Link", text: $link, placeholder: "https://", autocaps: false, keyboard: .URL)
                }

                if let error {
                    Section { Text(error).foregroundStyle(.red).font(.footnote) }
                }
            }
            .navigationTitle("Edit Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() }
                    else { Button("Save") { Task { await save() } } }
                }
            }
            .task(id: avatarItem) { await loadPickedAvatar() }
        }
    }

    private func loadPickedAvatar() async {
        guard let avatarItem else { return }
        if let data = try? await avatarItem.loadTransferable(type: Data.self),
           let img = UIImage(data: data) {
            newAvatar = img
        }
    }

    private func save() async {
        saving = true
        error = nil
        defer { saving = false }
        do {
            // Upload a new avatar first, if one was picked.
            if let newAvatar, let jpeg = newAvatar.jpegData(compressionQuality: 0.85) {
                let resp = try await env.api.uploadAvatar(imageData: jpeg)
                avatarCid = resp.avatarCid
            }
            _ = try await env.api.updateProfile(
                displayName: displayName,
                username: username,
                bio: bio,
                link: link
            )
            await env.refreshOwnProfile()
            await onSaved()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct LabeledTextField: View {
    let title: String
    @Binding var text: String
    var placeholder: String = ""
    var autocaps = true
    var keyboard: UIKeyboardType = .default

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textInputAutocapitalization(autocaps ? .sentences : .never)
                .autocorrectionDisabled(!autocaps)
                .keyboardType(keyboard)
        }
    }
}
