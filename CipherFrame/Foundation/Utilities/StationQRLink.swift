import Foundation

/// The station identity a QR code carries, and the parser that reads one back.
///
/// The payload is the station's IPNS subdomain gateway URL —
/// `https://<k51…>.ipns.dweb.link` — and deliberately *not* the station's
/// `endpoint`:
///
///   * The IPNS name is the station's permanent identity. `endpoint` is an
///     ephemeral Cloudflare quick-tunnel URL that changes every time cloudflared
///     restarts, so a code encoding it goes stale silently — screenshotted,
///     printed, taped to a fridge, and dead by next week with nothing to
///     indicate it ever worked. The IPNS name stays valid indefinitely.
///   * It doubles as a real web link. Someone who scans it with the stock iOS
///     Camera app lands on the station's public.json in a browser, rather than
///     an opaque blob only this app can make sense of.
///   * The subdomain form (`<name>.ipns.dweb.link`) rather than the path form
///     (`dweb.link/ipns/<name>`) is the one the station's owner reports working
///     most reliably.
///
/// Byte-identical in contract to CipherVault's `StationQRLink`: the two apps are
/// clients of the same protocol, and a code shown by one has to scan in the other.
enum StationQRLink {

    /// Subdomain gateway used for the encoded URL.
    static let gatewayHost = "ipns.dweb.link"

    /// The exact string a QR code encodes for a station.
    static func url(forIPNSName name: String) -> String {
        "https://\(name).\(gatewayHost)"
    }

    /// Normalize a stored IPNS name into a label that can actually be used as a
    /// DNS subdomain, or nil if it can't be.
    ///
    /// `IPNSRecordResolver.canonicalName` converts a base58 peer id
    /// (`12D3KooW…`) into the equivalent base36 `k51…` CIDv1 — necessary because
    /// base58 is mixed-case and DNS labels are not, so a raw peer id cannot be a
    /// subdomain. The result is then checked by trying to pull the Ed25519 key
    /// back out of it: that succeeds only for a well-formed CIDv1 libp2p-key,
    /// which simultaneously proves the string is 62 base36 characters (a legal
    /// label) and that the name is self-certifying — the same property
    /// `IPNSRecordResolver` relies on to verify the record it fetches.
    static func canonicalLabel(_ rawName: String?) -> String? {
        guard let raw = rawName?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
              let canonical = IPNSRecordResolver.canonicalName(raw)?.lowercased(),
              IPNSRecordResolver.ed25519Key(fromName: canonical) != nil else { return nil }
        return canonical
    }

    /// Pull an IPNS name out of whatever was scanned or pasted.
    ///
    /// Accepts the subdomain URL this app emits, the `/ipns/<name>` path form
    /// other gateways hand out, and a bare `k51…` name or peer id someone typed
    /// in. Anything else returns nil — a scanned code is untrusted input, so the
    /// only thing taken from it is a name that resolves through our own verified
    /// IPNS path, never an arbitrary URL to talk to.
    static func ipnsName(fromScanned text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let url = URL(string: trimmed) {
            if let host = url.host()?.lowercased() {
                // Subdomain form: <name>.ipns.<gateway>
                let labels = host.split(separator: ".")
                if labels.count >= 2, labels[1] == "ipns",
                   let name = canonicalLabel(String(labels[0])) { return name }
            }
            // Path form: <gateway>/ipns/<name>
            let segments = url.path.split(separator: "/")
            if segments.count >= 2, segments[0] == "ipns",
               let name = canonicalLabel(String(segments[1])) { return name }
        }

        return canonicalLabel(trimmed)
    }
}
