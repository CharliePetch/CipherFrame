import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// Shows the station's IPNS link as a QR code, so someone can point a camera at
/// it and send a follow request. See `StationQRLink` for why the code carries the
/// IPNS name rather than the station endpoint.
struct StationQRCodeSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale

    @State private var ipnsName: String?
    @State private var qrImage: UIImage?
    @State private var didLoad = false
    @State private var didCopy = false

    /// Displayed side of the code. A k51 subdomain URL is 85 characters, which at
    /// correction level H comes out as a 55-module symbol — 240pt gives each
    /// module about 4.4pt, still readable by another phone held a foot away.
    private static let codeSide: CGFloat = 240

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    if let name = ipnsName {
                        codeCard
                        nameBlock(name)
                        actions(for: name)
                    } else if didLoad {
                        noNameState
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Station QR Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                guard !didLoad else { return }
                didLoad = true
                let stored = env.credentialStore.credentials?.ipnsRecoveryName
                guard let name = StationQRLink.canonicalLabel(stored) else { return }
                ipnsName = name
                // Rendered in device pixels, not points: a bitmap coarser than
                // the screen would be stretched at draw time, which is the one
                // thing the whole-number scaling below exists to avoid.
                qrImage = QRCodeRenderer.image(
                    for: StationQRLink.url(forIPNSName: name),
                    side: Self.codeSide * displayScale
                )
            }
        }
    }

    // MARK: - Code

    private var codeCard: some View {
        VStack(spacing: 16) {
            Group {
                if let qrImage {
                    Image(uiImage: qrImage)
                        .interpolation(.none)   // keep the module edges hard (see QRCodeRenderer)
                        .resizable()
                        .frame(width: Self.codeSide, height: Self.codeSide)
                } else {
                    ProgressView()
                        .frame(width: Self.codeSide, height: Self.codeSide)
                }
            }
            // Black on white, in an app whose chrome follows the system theme: a
            // scanner expects dark modules on a light field, and an inverted code
            // fails outright on plenty of readers. Deliberate, documented
            // exception to the theme — not a styling oversight.
            // The 24pt margin is the QR "quiet zone": CIQRCodeGenerator emits the
            // symbol alone, and the spec wants 4 clear modules around it.
            .padding(24)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 12))

            Text("Have someone scan this in CipherFrame to send you a follow request. Any other scanner just opens my station's public page.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    // MARK: - Name

    private func nameBlock(_ name: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("IPNS NAME")
                .font(.caption.weight(.semibold))
                .kerning(0.8)
                .foregroundStyle(CipherTheme.accent)

            Text(name)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)

            Text("This name is permanent. My tunnel URL changes every time the station restarts; this one doesn't.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(CipherTheme.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12).stroke(CipherTheme.border, lineWidth: 1)
        }
    }

    // MARK: - Actions

    private func actions(for name: String) -> some View {
        let link = StationQRLink.url(forIPNSName: name)
        return VStack(spacing: 12) {
            Button {
                UIPasteboard.general.string = link
                didCopy = true
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    didCopy = false
                }
            } label: {
                Label(didCopy ? "Copied" : "Copy link", systemImage: didCopy ? "checkmark" : "doc.on.doc")
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
            }
            .buttonStyle(.borderedProminent)

            if let url = URL(string: link) {
                ShareLink(item: url) {
                    Label("Share link", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: - No name yet

    private var noNameState: some View {
        VStack(spacing: 12) {
            Image(systemName: "antenna.radiowaves.left.and.right.slash")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)

            Text("No IPNS name yet")
                .font(.headline)

            // An honest empty state beats a QR code that can't work: without a
            // base36 name there is no valid DNS label, so any code drawn here
            // would scan into a hostname that doesn't resolve.
            Text("My station hasn't published an IPNS name yet — it does that within a few minutes of coming online. Open Settings again once it has.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 32)
    }
}

// MARK: - QR generation

/// Draws a QR code with CoreImage. No third-party dependency: the app has none
/// for drawing, and BRAND.md's "inline SVG only, no icon fonts or libraries" rule
/// applies to a QR library in spirit.
enum QRCodeRenderer {

    static func image(for string: String, side: CGFloat) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        // "H" — up to 30% of the symbol can be obscured and still decode. A code
        // read off someone else's screen, at an angle, with a fingerprint over
        // it, needs that headroom far more than it needs "L"'s smaller symbol.
        filter.correctionLevel = "H"

        guard let output = filter.outputImage, output.extent.width >= 1 else { return nil }

        // The generator emits one pixel per module (~39pt square). Scale by a
        // whole number with a plain affine transform so every module lands on an
        // exact block of pixels — a fractional scale, or any smooth
        // interpolation, softens the module boundaries enough to cost real scan
        // reliability at distance.
        let scale = max(1, (side / output.extent.width).rounded(.down))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))

        guard let cgImage = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
