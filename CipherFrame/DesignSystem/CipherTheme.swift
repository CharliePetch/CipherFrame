import SwiftUI

/// CipherFrame visual language. Instagram-style neutral chrome with the
/// Cipher brand teal accent (matching the protocol website palette).
enum CipherTheme {
    /// Primary accent — Cipher brand teal.
    static let accent = Color("CipherAccent")
    /// Kept for source compatibility with existing selection-state call sites
    /// (checkmarks, selected borders in the Composer flow). The brand system
    /// defines exactly one accent, so this is no longer a distinct brighter
    /// shade — it resolves to the same CipherAccent asset as `accent`.
    static let accentBright = Color("CipherAccent")

    static let accentSoft = Color("CipherAccentSoft")
    static let background = Color("CipherBackground")
    static let foreground = Color("CipherForeground")
    static let muted = Color("CipherMuted")
    static let border = Color("CipherBorder")
    static let card = Color("CipherCard")
    static let danger = Color("CipherDanger")

    /// A warm "Kodachrome" gradient used on the post button + story rings.
    static let ring = LinearGradient(
        colors: [Color(red: 0.93, green: 0.42, blue: 0.18),
                 Color(red: 0.86, green: 0.18, blue: 0.36),
                 Color(red: 0.45, green: 0.20, blue: 0.62)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )

    static let separator = Color(uiColor: .separator)
    static let secondaryBackground = Color(uiColor: .secondarySystemBackground)
    static let tertiaryBackground = Color(uiColor: .tertiarySystemBackground)
}

extension View {
    /// Standard horizontal gutter for content rows.
    func cipherGutter() -> some View { self.padding(.horizontal, 14) }
}

/// The Cipher mark — a node orbited by a ring. Faithfully ported from the
/// canonical web component (website/components/Logo.tsx CipherMark): a
/// circle of radius 4.2 and an ellipse of rx 13 / ry 6 rotated -30 degrees,
/// both in a 32x32 space, both STROKED (not filled) at stroke-width 2 — the
/// web version uses fill="none" on the parent <svg>, so neither shape is
/// filled. Do not fill these shapes; a filled node is the separate app-icon
/// treatment (see brand/icons/), not this component.
///
/// Inherits color from .foregroundStyle() like any SF Symbol, so it drops
/// into an existing Label/Image slot without extra plumbing. Scales via
/// `size`; the default 24 matches the web mark's typical inline use.
struct CipherMark: View {
    var size: CGFloat = 24

    var body: some View {
        let strokeWidth = size * (2.0 / 32.0)
        ZStack {
            Ellipse()
                .stroke(lineWidth: strokeWidth)
                .frame(width: size * (26.0 / 32.0), height: size * (12.0 / 32.0))
                .rotationEffect(.degrees(-30))
            Circle()
                .stroke(lineWidth: strokeWidth)
                .frame(width: size * (8.4 / 32.0), height: size * (8.4 / 32.0))
        }
        .frame(width: size, height: size)
    }
}
