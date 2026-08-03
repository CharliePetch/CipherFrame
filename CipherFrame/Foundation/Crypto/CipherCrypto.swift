import Foundation
import Sodium
import Clibsodium
import CryptoKit
import SwiftKyber
import SwiftDilithium

/// Post-quantum cryptographic primitives for CipherFrame.
///
/// Mirrors the station's `pqcrypto.py`:
///   * ML-KEM-768 (FIPS 203) — content envelopes (KEM-DEM key wrapping)
///   * ML-DSA-65  (FIPS 204) — device-auth request signatures
///
/// The symmetric layer (XSalsa20-Poly1305 / libsodium SecretBox) and BLAKE2b KDF
/// are unchanged from the classical protocol and stay on libsodium.
///
/// Backed by the pure-Swift SwiftKyber / SwiftDilithium packages, which implement
/// the same FIPS standards (and encodings) as the station's kyber-py / dilithium-py,
/// so public keys, ciphertexts, and signatures interoperate across them.
final class CipherCrypto {
    private let sodium = Sodium()

    // MARK: - Keypair Generation

    /// Generate an ML-KEM-768 keypair (content encryption).
    /// Returns (encapsulationKeyHex /*ek, 1184 B*/, decapsulationKeyHex /*dk, 2400 B*/).
    func generateMLKEMKeypair() -> (publicKey: String, secretKey: String) {
        let kp = SwiftKyber.Kyber.GenerateKeyPair(kind: .K768)
        return (Data(kp.encap.keyBytes).hexEncodedString(),
                Data(kp.decap.keyBytes).hexEncodedString())
    }

    /// Generate an ML-DSA-65 keypair (auth signing).
    /// Returns (publicKeyHex /*pk, 1952 B*/, secretKeyHex /*sk, 4032 B*/).
    func generateMLDSAKeypair() -> (publicKey: String, secretKey: String) {
        let kp = SwiftDilithium.Dilithium.GenerateKeyPair(kind: .ML_DSA_65)
        return (Data(kp.pk.keyBytes).hexEncodedString(),
                Data(kp.sk.keyBytes).hexEncodedString())
    }

    // MARK: - ML-DSA-65 request signing

    /// Sign a canonical request string with the device's ML-DSA-65 secret key.
    /// Returns the base64 signature for the `x-cipher-sig` header, or nil on failure.
    ///
    /// Uses empty context (FIPS 204 "pure" ML-DSA) to match the station's
    /// `dilithium_py` default. Randomized (hedged) signing — still verifiable by
    /// the station's standard verifier.
    func signMLDSA(secretKeyHex: String, message: Data) -> String? {
        guard let skData = Data(hexString: secretKeyHex),
              let sk = try? SwiftDilithium.SecretKey(keyBytes: Array(skData)) else {
            return nil
        }
        let signature = sk.Sign(message: Array(message), randomize: true)
        return Data(signature).base64EncodedString()
    }

    // MARK: - ML-KEM-768 envelope sealing (KEM-DEM)

    /// Wrap a 32-byte symmetric key to a recipient's ML-KEM-768 public key.
    ///
    /// Wire format (matches the station's `pqcrypto.seal_key`; the inverse of
    /// `openEnvelope` below):
    ///     len(kem_ct) [2 bytes, big-endian] || kem_ct || SecretBox(wrap_key).encrypt(sym_key)
    /// where  wrap_key = BLAKE2b(shared_secret, digest_size=32, person="orbit-kem").
    ///
    /// Used to pre-upload-encrypt posts client-side: the caller seals the
    /// post's symmetric key to the STATION's own ML-KEM public key (from
    /// `/profile`) so the station can recover it without ever receiving the
    /// key — or the file plaintext — over a classical (non-PQ) channel.
    func sealKey(_ symKey: Data, forRecipientPublicKeyHex recipientPubHex: String) -> String? {
        guard symKey.count == 32,
              let pubData = Data(hexString: recipientPubHex),
              let ek = try? SwiftKyber.EncapsulationKey(keyBytes: Array(pubData)) else {
            return nil
        }

        let (sharedSecret, kemCt) = ek.Encapsulate()
        guard sharedSecret.count == 32, kemCt.count <= 0xFFFF else { return nil }

        guard let wrapKey = blake2bPersonal(sharedSecret, personal: "orbit-kem"),
              let sealed = secretBoxEncrypt(plaintext: symKey, key: wrapKey) else {
            return nil
        }

        var envelope = Data()
        envelope.append(UInt8((kemCt.count >> 8) & 0xFF))
        envelope.append(UInt8(kemCt.count & 0xFF))
        envelope.append(contentsOf: kemCt)
        envelope.append(sealed)
        return envelope.hexEncodedString()
    }

    // MARK: - ML-KEM-768 envelope opening (KEM-DEM)

    /// Recover a wrapped 32-byte symmetric key from an ML-KEM-768 envelope using
    /// the device's decapsulation (secret) key.
    ///
    /// Wire format (matches the station's `pqcrypto.seal_key`):
    ///     len(kem_ct) [2 bytes, big-endian] || kem_ct || SecretBox(wrap_key).encrypt(sym_key)
    /// where  wrap_key = BLAKE2b(shared_secret, digest_size=32, person="orbit-kem").
    func openEnvelope(envelopeHex: String, mlkemSecretKeyHex: String) -> Data? {
        guard let raw = Data(hexString: envelopeHex), raw.count >= 2,
              let dkData = Data(hexString: mlkemSecretKeyHex) else {
            return nil
        }

        // Parse: 2-byte big-endian ciphertext length, then kem_ct, then sealed key.
        let ctLen = (Int(raw[0]) << 8) | Int(raw[1])
        guard raw.count >= 2 + ctLen else { return nil }
        let kemCt = Array(raw[2 ..< (2 + ctLen)])
        let sealed = Data(raw[(2 + ctLen)...])

        // ML-KEM-768 decapsulation → 32-byte shared secret.
        guard let decap = try? SwiftKyber.DecapsulationKey(keyBytes: Array(dkData)),
              let sharedSecret = try? decap.Decapsulate(ct: kemCt),
              sharedSecret.count == 32 else {
            return nil
        }

        // wrap_key = BLAKE2b(shared_secret, person="orbit-kem"); then SecretBox-open.
        guard let wrapKey = blake2bPersonal(sharedSecret, personal: "orbit-kem") else {
            return nil
        }
        return secretBoxDecrypt(ciphertext: sealed, key: wrapKey)
    }

    // MARK: - BLAKE2b (personalized)

    /// BLAKE2b-256 with a personalization string and zero salt, matching Python's
    /// `hashlib.blake2b(data, digest_size=32, person=...)`.
    private func blake2bPersonal(_ input: [UInt8], personal: String) -> Data? {
        var out = [UInt8](repeating: 0, count: 32)

        // Personal must be exactly 16 bytes (string, zero-padded).
        var personalBytes = [UInt8](personal.utf8)
        guard personalBytes.count <= 16 else { return nil }
        personalBytes.append(contentsOf: [UInt8](repeating: 0, count: 16 - personalBytes.count))

        let salt = [UInt8](repeating: 0, count: 16)

        let rc = crypto_generichash_blake2b_salt_personal(
            &out, 32,                       // output, output length
            input, UInt64(input.count),     // input, input length
            nil, 0,                         // key, key length (none)
            salt,                           // salt (16 zero bytes)
            personalBytes                   // personal (16 bytes)
        )
        guard rc == 0 else { return nil }
        return Data(out)
    }

    // MARK: - SecretBox Encrypt

    /// Generate a fresh random 32-byte symmetric key for a new post.
    func generateSymmetricKey() -> Data? {
        guard let bytes = sodium.randomBytes.buf(length: 32) else { return nil }
        return Data(bytes)
    }

    /// Encrypt with SecretBox, returning nonce-prepended ciphertext (matches
    /// what `secretBoxDecrypt` expects, and what the station's
    /// `nacl.secret.SecretBox.encrypt` produces).
    func secretBoxEncrypt(plaintext: Data, key: Data) -> Data? {
        guard key.count == 32 else { return nil }
        // `Sodium.secretBox.seal` has two same-argument overloads (combined vs.
        // separated nonce); the return type annotation is required to disambiguate.
        let sealed: Bytes? = sodium.secretBox.seal(message: Array(plaintext), secretKey: Array(key))
        guard let sealed else { return nil }
        return Data(sealed)
    }

    /// Encrypt and hex-encode with SecretBox (matches the station's
    /// `_encrypt_metadata`, which stores metadata as nonce+ciphertext hex).
    func secretBoxEncryptHex(plaintext: Data, key: Data) -> String? {
        secretBoxEncrypt(plaintext: plaintext, key: key)?.hexEncodedString()
    }

    // MARK: - SecretBox Decrypt

    /// Decrypt SecretBox ciphertext (nonce prepended) with the given symmetric key.
    func secretBoxDecrypt(ciphertext: Data, key: Data) -> Data? {
        guard key.count == 32 else { return nil }

        guard let decrypted = sodium.secretBox.open(
            nonceAndAuthenticatedCipherText: Array(ciphertext),
            secretKey: Array(key)
        ) else {
            return nil
        }

        return Data(decrypted)
    }

    /// Decrypt hex-encoded SecretBox ciphertext.
    func secretBoxDecryptHex(ciphertextHex: String, key: Data) -> Data? {
        guard let ciphertext = Data(hexString: ciphertextHex) else { return nil }
        return secretBoxDecrypt(ciphertext: ciphertext, key: key)
    }

    // MARK: - SHA-256

    /// Compute SHA-256 hash and return as lowercase hex string.
    func sha256(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
