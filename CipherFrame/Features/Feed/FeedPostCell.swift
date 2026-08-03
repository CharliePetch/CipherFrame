import SwiftUI

/// A single feed post: author header, media, audience badge, caption, timestamp.
struct FeedPostCell: View {
    let item: FeedItem
    var onTapAuthor: (FeedAuthor) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            PostMediaView(item: item)
            footer
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 6)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { onTapAuthor(item.author) } label: {
                AvatarView(avatarCid: item.author.avatarCid, name: item.author.displayName, size: 34, ringed: true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.author.displayName).font(.subheadline.weight(.semibold))
                if let handle = item.author.handle {
                    Text(handle).font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer()
            audienceBadge
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var audienceBadge: some View {
        Group {
            switch item.entry.audienceMode {
            case "public":
                Label("Public", systemImage: "globe").labelStyle(.iconOnly)
            case "specific":
                Label("Close friends", systemImage: "star.fill").labelStyle(.iconOnly)
                    .foregroundStyle(.green)
            default:
                Label("Followers", systemImage: "lock.fill").labelStyle(.iconOnly)
                    .foregroundStyle(CipherTheme.accent)
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let caption = item.caption, !caption.isEmpty {
                (Text(item.author.displayName).font(.subheadline.weight(.semibold))
                 + Text("  ").font(.subheadline)
                 + Text(caption).font(.subheadline))
                    .lineLimit(4)
            }
            Text(item.date, format: .relative(presentation: .named))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }
}
