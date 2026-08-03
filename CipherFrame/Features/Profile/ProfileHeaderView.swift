import SwiftUI

struct ProfileHeaderView: View {
    let profile: StationProfile
    let clientProfile: CipherClientProfile?
    let isOwn: Bool
    let isFollowing: Bool
    let isBusy: Bool
    var onEdit: () -> Void = {}
    var onPrivacy: () -> Void = {}
    var onFollowToggle: () -> Void = {}

    private var postCount: Int {
        profile.manifestPostsByClient?[Constants.clientName] ?? profile.manifestPosts ?? 0
    }
    private var name: String { clientProfile?.bestName(fallbackUid: profile.uid) ?? profile.shortUid }
    private var isPrivate: Bool { clientProfile?.isPrivate == true }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 22) {
                AvatarView(avatarCid: clientProfile?.avatarCid, name: name, size: 84, ringed: true)
                stat(postCount, "Posts")
                stat(profile.followersCount ?? 0, "Followers")
                stat(profile.followingCount ?? 0, "Following")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(name).font(.subheadline.weight(.semibold))
                    if isPrivate {
                        Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if let bio = clientProfile?.bio, !bio.isEmpty {
                    Text(bio).font(.subheadline)
                }
                if let link = clientProfile?.link, !link.isEmpty, let url = URL(string: link) {
                    Link(destination: url) {
                        Label(link.replacingOccurrences(of: "https://", with: "")
                                  .replacingOccurrences(of: "http://", with: ""),
                              systemImage: "link")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(CipherTheme.accent)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isOwn {
                HStack(spacing: 8) {
                    Button(action: onEdit) {
                        Text("Edit Profile").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    Button(action: onPrivacy) {
                        Label(isPrivate ? "Private" : "Public",
                              systemImage: isPrivate ? "lock.fill" : "globe")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(isPrivate ? CipherTheme.accent : .secondary)
                }
            } else {
                Button(action: onFollowToggle) {
                    Group {
                        if isBusy { ProgressView() }
                        else { Text(isFollowing ? "Following" : "Follow").frame(maxWidth: .infinity) }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(isFollowing ? .gray : CipherTheme.accent)
                .disabled(isBusy)
            }
        }
        .padding(.horizontal, 16)
    }

    private func stat(_ value: Int, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text("\(value)").font(.headline)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
