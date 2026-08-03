import SwiftUI

/// Circular avatar from a public avatar CID, with a gradient-initial fallback.
struct AvatarView: View {
    let avatarCid: String?
    let name: String
    var size: CGFloat = 40
    var ringed: Bool = false

    var body: some View {
        RemoteImage(cid: avatarCid) {
            ZStack {
                CipherTheme.ring
                Text(initials)
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .scaledToFill()
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay {
            if ringed {
                Circle().strokeBorder(CipherTheme.ring, lineWidth: 2.5)
                    .padding(-3)
            }
        }
    }

    private var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let letters = parts.compactMap { $0.first }.map(String.init).joined()
        return letters.isEmpty ? String(name.prefix(1)).uppercased() : letters.uppercased()
    }
}
