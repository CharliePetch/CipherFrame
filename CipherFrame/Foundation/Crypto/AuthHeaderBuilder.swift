import Foundation

/// Builds the authentication headers for protected Cipher Station endpoints.
///
/// Auth is an ML-DSA-65 signature over the canonical request string
///   METHOD\nPATH\nUID\nDEVICE_UID\nTIMESTAMP\nNONCE\nBODY_SHA256
/// sent base64-encoded in `x-cipher-sig`. (Replaces the old X25519-ECDH→HMAC scheme.)
struct AuthHeaderBuilder {
    let crypto: CipherCrypto
    let credentials: DeviceCredentials

    init(crypto: CipherCrypto, credentials: DeviceCredentials) {
        self.crypto = crypto
        self.credentials = credentials
    }

    /// Build the 6 authentication headers. Returns nil if signing fails (e.g. a
    /// malformed stored ML-DSA key) so the caller can surface an auth error.
    func buildHeaders(method: String, path: String, bodyData: Data) -> [String: String]? {
        let timestamp = String(Int(Date().timeIntervalSince1970))
        let nonce = Data.randomHex(byteCount: 16)
        let bodySha256 = crypto.sha256(bodyData)

        // Must match the station's auth._canonical exactly.
        let canonical = [
            method.uppercased(),
            path,
            credentials.stationUid,
            credentials.deviceUid,
            timestamp,
            nonce,
            bodySha256
        ].joined(separator: "\n")

        guard let signature = crypto.signMLDSA(
            secretKeyHex: credentials.mldsaSkHex,
            message: Data(canonical.utf8)
        ) else {
            return nil
        }

        return [
            "x-cipher-uid": credentials.stationUid,
            "x-cipher-device": credentials.deviceUid,
            "x-cipher-ts": timestamp,
            "x-cipher-nonce": nonce,
            "x-cipher-body-sha256": bodySha256,
            "x-cipher-sig": signature
        ]
    }
}
