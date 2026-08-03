import Foundation

// MARK: - Pairing Start

struct PairingStartRequest: Codable {
    let deviceUid: String
    let mlkemPublicKey: String   // ML-KEM-768 (content)
    let mldsaPublicKey: String   // ML-DSA-65 (auth)

    enum CodingKeys: String, CodingKey {
        case deviceUid = "device_uid"
        case mlkemPublicKey = "mlkem_public_key"
        case mldsaPublicKey = "mldsa_public_key"
    }
}

struct PairingStartResponse: Codable {
    let status: String
    let pairingId: String
    let expiresInSeconds: Int

    enum CodingKeys: String, CodingKey {
        case status
        case pairingId = "pairing_id"
        case expiresInSeconds = "expires_in_seconds"
    }
}

// MARK: - Pairing Confirm

struct PairingConfirmRequest: Codable {
    let pairingId: String
    let pin: String

    enum CodingKeys: String, CodingKey {
        case pairingId = "pairing_id"
        case pin
    }
}

struct PairingConfirmResponse: Codable {
    let status: String
    let action: String?
    let uid: String
    let deviceUid: String

    enum CodingKeys: String, CodingKey {
        case status, action, uid
        case deviceUid = "device_uid"
    }
}
