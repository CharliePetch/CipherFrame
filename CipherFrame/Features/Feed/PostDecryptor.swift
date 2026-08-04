import Foundation

/// Recovers the symmetric key + plaintext for an Cipher Station post.
///
/// Two decryption paths, depending on authorship:
///  • OWN posts — the manifest's self-envelope is sealed to the *station's* ML-KEM
///    key, which the device doesn't hold. The device calls `/rewrap` to get an
///    envelope re-sealed to its own ML-KEM key, then opens that.
///  • FOLLOWED posts — the author sealed an envelope to *our* uid using the
///    ML-KEM key we supplied when following, so we open `envelopes[myUid]` directly.
///  • PUBLIC posts — plaintext on IPFS, no key needed.
@MainActor
final class PostDecryptor {
    private let api: CipherAPIClient
    private let gateway: IPFSGateway
    private let crypto: CipherCrypto
    private let credentialStore: CredentialStore

    /// Cache recovered symmetric keys so we don't re-`/rewrap` or re-fetch envelopes.
    /// Plaintext keys for ONE station's posts — dropped on a station switch.
    private var symKeyCache: [String: Data] = [:]

    /// Forget every recovered key. Called when the active station changes: these
    /// were opened with the previous station's ML-KEM secret key and must not
    /// survive into another identity's session.
    func reset() {
        symKeyCache.removeAll()
    }

    init(api: CipherAPIClient, gateway: IPFSGateway, crypto: CipherCrypto, credentialStore: CredentialStore) {
        self.api = api
        self.gateway = gateway
        self.crypto = crypto
        self.credentialStore = credentialStore
    }

    private var myUid: String? { credentialStore.credentials?.stationUid }
    private var myMlkemSkHex: String? { credentialStore.credentials?.mlkemSkHex }

    struct Resolved {
        let metadata: PostMetadata
        let symKey: Data?     // nil for public posts
    }

    /// Resolve a post's metadata + symmetric key WITHOUT downloading the media.
    ///
    /// `publishedBy` is the uid of the station this post came from — the station
    /// whose manifest listed it. It is passed down to every CID fetch so content
    /// we can get in one hop is not routed through a public gateway. It is NOT
    /// the same thing as `isOwn`: a post can belong to a station this device is
    /// paired to while some other station is the active identity.
    func resolve(entry: CipherPostEntry, isOwn: Bool, publishedBy stationUid: String?) async -> Resolved? {
        if entry.isPublic {
            return Resolved(metadata: entry.publicMetadata ?? PostMetadata(), symKey: nil)
        }
        guard let symKey = await symmetricKey(for: entry, isOwn: isOwn, publishedBy: stationUid) else { return nil }

        var meta = PostMetadata()
        if let hex = entry.encryptedMetadataHex,
           let raw = crypto.secretBoxDecryptHex(ciphertextHex: hex, key: symKey),
           let decoded = try? JSONDecoder().decode(PostMetadata.self, from: raw) {
            meta = decoded
        }
        return Resolved(metadata: meta, symKey: symKey)
    }

    /// Download + decrypt the media bytes for a post (using the already-resolved key).
    ///
    /// The largest payload in the app, and the one that was failing: `publishedBy`
    /// gets it from the station that holds it rather than from a gateway that has
    /// to go find it.
    func loadMedia(entry: CipherPostEntry, symKey: Data?, publishedBy stationUid: String?) async -> Data? {
        do {
            let blob = try await gateway.fetch(cid: entry.postCid, publishedBy: stationUid)
            if entry.isPublic { return blob }
            guard let symKey, let plain = crypto.secretBoxDecrypt(ciphertext: blob, key: symKey) else { return nil }
            return plain
        } catch {
            print("[CipherFrame] loadMedia failed for \(entry.postCid): \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Symmetric key recovery

    private func symmetricKey(for entry: CipherPostEntry, isOwn: Bool, publishedBy stationUid: String?) async -> Data? {
        if let cached = symKeyCache[entry.postCid] { return cached }
        guard let skHex = myMlkemSkHex, let envCid = entry.envelopesCid else { return nil }

        var symKey: Data?
        if isOwn {
            // Re-seal the post key to this device, then open it.
            if let resp = try? await api.rewrap(postCid: entry.postCid, envelopesCid: envCid) {
                symKey = crypto.openEnvelope(envelopeHex: resp.result.envelope, mlkemSecretKeyHex: skHex)
            }
        } else {
            guard let myUid else { return nil }
            // envelopes_cid is a manifest entry, so the publishing station serves
            // it too when we are paired to it; otherwise this is a gateway fetch
            // exactly as before.
            if let env = try? await gateway.fetchJSON(cid: envCid, as: PostEnvelopes.self, publishedBy: stationUid),
               let sealed = env.envelopes[myUid] {
                symKey = crypto.openEnvelope(envelopeHex: sealed, mlkemSecretKeyHex: skHex)
            }
        }

        if let symKey { symKeyCache[entry.postCid] = symKey }
        return symKey
    }
}
