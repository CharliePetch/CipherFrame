import Foundation
import CryptoKit

/// Resolves an IPNS name without an IPFS node and without trusting a caching
/// gateway's *resolved* output.
///
/// It fetches the raw **signed IPNS record** from the IPFS Delegated Routing v1
/// HTTP API (`GET /routing/v1/ipns/{name}` with `Accept:
/// application/vnd.ipfs.ipns-record`), then verifies the Ed25519 SignatureV2
/// locally with CryptoKit. For `k51…` (base36 CIDv1 libp2p-key) names the public
/// key is embedded in the name itself, so the record is self-certifying — a
/// malicious router can't forge the value. Because the record carries a
/// `Sequence` number and `Validity`, stale/replayed records are rejected, and the
/// resolved value is a content-addressed `/ipfs/<cid>` whose fetch can't be stale.
enum IPNSRecordResolver {

    /// Public delegated-routing endpoints that serve signed IPNS records.
    /// No-SLA public infrastructure — used as a best-effort recovery path with
    /// the existing gateway fallback still behind it.
    static let routers = [
        "https://delegated-ipfs.dev/routing/v1/ipns/",
    ]

    struct Resolved {
        let path: String        // "/ipfs/<cid>"
        let cid: String
        let sequence: UInt64
        let validUntil: Date?
    }

    /// Fetch + verify the current record for an IPNS name. Accepts either the
    /// base36 `k51…` form or a base58 peer id (`12D3KooW…`), normalizing to the
    /// canonical `k51…` used by the routing API and signature verification — so it
    /// works for sessions paired before the station advertised `ipns_name`.
    static func resolve(name: String, session: URLSession) async -> Resolved? {
        guard let k51 = canonicalName(name), let pub = ed25519Key(fromName: k51) else { return nil }
        for base in routers {
            guard let url = URL(string: base + k51) else { continue }
            var req = URLRequest(url: url)
            req.setValue("application/vnd.ipfs.ipns-record", forHTTPHeaderField: "Accept")
            req.timeoutInterval = 20
            guard let (data, resp) = try? await session.data(for: req),
                  let http = resp as? HTTPURLResponse,
                  (200...299).contains(http.statusCode), !data.isEmpty else { continue }
            if let r = verify(record: [UInt8](data), pub: pub) { return r }
        }
        return nil
    }

    // MARK: - Parse + verify a record (pure; unit-testable)

    static func verify(record: [UInt8], pub: Data) -> Resolved? {
        let fields = protoFields(record)
        guard let sigV2 = fields[8]?.first, let dataField = fields[9]?.first else { return nil }

        // SignatureV2 covers  "ipns-signature:" || data(field 9), raw bytes.
        var signingInput = [UInt8]("ipns-signature:".utf8)
        signingInput.append(contentsOf: dataField)
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: pub),
              key.isValidSignature(Data(sigV2), for: Data(signingInput)) else { return nil }

        let map = cborMap(dataField)
        guard let valueBytes = map["Value"]?.bytes,
              let path = String(bytes: valueBytes, encoding: .utf8),
              path.hasPrefix("/ipfs/") else { return nil }

        var validUntil: Date?
        if let vb = map["Validity"]?.bytes, let s = String(bytes: vb, encoding: .utf8) {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            validUntil = f.date(from: s)
            if let vu = validUntil, vu <= Date() { return nil }   // expired record
        }

        return Resolved(path: path,
                        cid: String(path.dropFirst("/ipfs/".count)),
                        sequence: map["Sequence"]?.uint ?? 0,
                        validUntil: validUntil)
    }

    // MARK: - Ed25519 public key from a base36 (k51…) name

    static func ed25519Key(fromName name: String) -> Data? {
        guard name.first == "k" else { return nil }   // multibase base36 prefix
        guard let raw = base36Decode(String(name.dropFirst())) else { return nil }
        // CIDv1(0x01) libp2p-key(0x72) identity-mh(0x00 len 0x24) PublicKey{Ed25519}(08 01 12 20) + 32
        guard raw.count == 40,
              raw[0] == 0x01, raw[1] == 0x72,
              raw[2] == 0x00, raw[3] == 0x24,
              raw[4] == 0x08, raw[5] == 0x01,
              raw[6] == 0x12, raw[7] == 0x20 else { return nil }
        return Data(raw[8..<40])
    }

    /// Normalize any IPNS name to the canonical base36 `k51…` form. Accepts a
    /// `k…` base36 name as-is, or converts a base58 peer id (`12D3KooW…`/`Qm…`)
    /// into the equivalent CIDv1 libp2p-key base36 string (same key, different
    /// encoding).
    static func canonicalName(_ name: String) -> String? {
        if name.hasPrefix("k") || name.hasPrefix("K") { return name }
        guard let mh = base58Decode(name) else { return nil }   // multihash of the key
        return "k" + base36Encode([0x01, 0x72] + mh)            // CIDv1 + libp2p-key codec
    }

    private static func base58Decode(_ s: String) -> [UInt8]? {
        let alpha = Array("123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz")
        var map = [Character: Int](); for (i, c) in alpha.enumerated() { map[c] = i }
        var zeros = 0; for c in s { if c == "1" { zeros += 1 } else { break } }
        var bytes: [UInt8] = [0]
        for ch in s {
            guard let v = map[ch] else { return nil }
            var carry = v
            for i in 0..<bytes.count { let acc = Int(bytes[i]) * 58 + carry; bytes[i] = UInt8(acc & 0xff); carry = acc >> 8 }
            while carry > 0 { bytes.append(UInt8(carry & 0xff)); carry >>= 8 }
        }
        var out = [UInt8](repeating: 0, count: zeros)
        out.append(contentsOf: bytes.reversed())
        return out
    }

    private static func base36Encode(_ data: [UInt8]) -> String {
        let alpha = Array("0123456789abcdefghijklmnopqrstuvwxyz")
        var zeros = 0; for b in data { if b == 0 { zeros += 1 } else { break } }
        var digits: [Int] = [0]
        for b in data {
            var carry = Int(b)
            for i in 0..<digits.count { let acc = digits[i] * 256 + carry; digits[i] = acc % 36; carry = acc / 36 }
            while carry > 0 { digits.append(carry % 36); carry /= 36 }
        }
        return String(repeating: "0", count: zeros) + String(digits.reversed().map { alpha[$0] })
    }

    private static func base36Decode(_ s: String) -> [UInt8]? {
        let alphabet = Array("0123456789abcdefghijklmnopqrstuvwxyz")
        var map = [Character: Int]()
        for (i, c) in alphabet.enumerated() { map[c] = i }
        var bytes: [UInt8] = [0]   // little-endian accumulator
        for ch in s {
            guard let v = map[ch] else { return nil }
            var carry = v
            for i in 0..<bytes.count {
                let acc = Int(bytes[i]) * 36 + carry
                bytes[i] = UInt8(acc & 0xff)
                carry = acc >> 8
            }
            while carry > 0 { bytes.append(UInt8(carry & 0xff)); carry >>= 8 }
        }
        return bytes.reversed()
    }

    // MARK: - Minimal protobuf field scan (length-delimited + varint/fixed)

    static func protoFields(_ b: [UInt8]) -> [Int: [[UInt8]]] {
        var out = [Int: [[UInt8]]]()
        var i = 0
        func varint() -> UInt64? {
            var result: UInt64 = 0, shift: UInt64 = 0
            while i < b.count {
                let byte = b[i]; i += 1
                result |= UInt64(byte & 0x7f) << shift
                if byte & 0x80 == 0 { return result }
                shift += 7
                if shift > 63 { return nil }
            }
            return nil
        }
        while i < b.count {
            guard let key = varint() else { break }
            let field = Int(key >> 3), wire = Int(key & 0x7)
            switch wire {
            case 0: _ = varint()
            case 2:
                guard let len = varint() else { return out }
                let end = min(i + Int(len), b.count)
                out[field, default: []].append(Array(b[i..<end]))
                i = end
            case 5: i = min(i + 4, b.count)
            case 1: i = min(i + 8, b.count)
            default: return out
            }
        }
        return out
    }

    // MARK: - Minimal CBOR decode (flat string-keyed map → uint / byte / text)

    static func cborMap(_ data: [UInt8]) -> [String: (major: Int, uint: UInt64, bytes: [UInt8])] {
        var out = [String: (major: Int, uint: UInt64, bytes: [UInt8])]()
        var i = 0
        func head() -> (Int, UInt64)? {
            guard i < data.count else { return nil }
            let b = data[i]; i += 1
            let major = Int(b >> 5); let info = b & 0x1f
            var val = UInt64(info)
            switch info {
            case 24: guard i < data.count else { return nil }; val = UInt64(data[i]); i += 1
            case 25: guard i + 1 < data.count else { return nil }
                     val = (UInt64(data[i]) << 8) | UInt64(data[i+1]); i += 2
            case 26: val = 0; for _ in 0..<4 { guard i < data.count else { return nil }; val = (val << 8) | UInt64(data[i]); i += 1 }
            case 27: val = 0; for _ in 0..<8 { guard i < data.count else { return nil }; val = (val << 8) | UInt64(data[i]); i += 1 }
            case 0...23: break
            default: return nil
            }
            return (major, val)
        }
        func take(_ n: UInt64) -> [UInt8] {
            let end = min(i + Int(n), data.count)
            let s = Array(data[i..<end]); i = end; return s
        }
        guard let (maj, n) = head(), maj == 5 else { return out }
        for _ in 0..<n {
            guard let (km, kl) = head(), km == 3 else { break }
            let key = String(bytes: take(kl), encoding: .utf8) ?? ""
            guard let (vm, vv) = head() else { break }
            if vm == 2 || vm == 3 { out[key] = (vm, vv, take(vv)) }
            else { out[key] = (vm, vv, []) }
        }
        return out
    }
}
