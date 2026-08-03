import Foundation

/// Post-quantum device credentials, stored in the Keychain after pairing.
///
/// The device holds two keypairs (mirroring the station):
///   * ML-KEM-768 — content envelopes. The station re-wraps post keys to
///     `mlkemPkHex` via /rewrap; the device opens them with `mlkemSkHex`.
///   * ML-DSA-65  — request auth. The device signs the canonical request string
///     with `mldsaSkHex`; the station verifies against the stored `mldsaPkHex`.
///
/// `stationMlkemPkHex` is the station's content public key (informational / for
/// future encrypt-to-station flows). Auth no longer needs the station's key,
/// since ML-DSA is asymmetric (no shared ECDH secret like the old X25519 path).
struct DeviceCredentials: Codable, Equatable {
    let mlkemSkHex: String          // device ML-KEM-768 decapsulation (secret) key
    let mlkemPkHex: String          // device ML-KEM-768 encapsulation (public) key
    let mldsaSkHex: String          // device ML-DSA-65 secret (signing) key
    let mldsaPkHex: String          // device ML-DSA-65 public key
    let deviceUid: String
    let stationUid: String
    let stationMlkemPkHex: String   // station ML-KEM-768 public key
    var stationEndpoint: String
    let ipfsPeerId: String?          // base58 libp2p peer id
    let ipnsName: String?            // base36 IPNS name (k51…) captured at pairing, gateway-ready

    /// Name to use for IPNS endpoint recovery (base36 when known, else peer id).
    var ipnsRecoveryName: String? {
        (ipnsName?.isEmpty == false ? ipnsName : nil) ?? ipfsPeerId
    }

    enum CodingKeys: String, CodingKey {
        case mlkemSkHex = "mlkem_sk_hex"
        case mlkemPkHex = "mlkem_pk_hex"
        case mldsaSkHex = "mldsa_sk_hex"
        case mldsaPkHex = "mldsa_pk_hex"
        case deviceUid = "device_uid"
        case stationUid = "station_uid"
        case stationMlkemPkHex = "station_mlkem_pk_hex"
        case stationEndpoint = "station_endpoint"
        case ipfsPeerId = "ipfs_peer_id"
        case ipnsName = "ipns_name"
    }
}
