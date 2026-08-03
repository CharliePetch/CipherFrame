import Foundation

enum APIError: Error, LocalizedError {
    case invalidURL
    case httpError(statusCode: Int, detail: String?)
    case decodingError(Error)
    case pairingExpired
    case pairingLocked
    case pairingThrottled
    case invalidPIN
    case notPaired
    case networkUnavailable
    case authenticationFailed
    case cryptoError(String)
    case ipfsError(String)
    case unknown(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid URL"
        case .httpError(let code, let detail):
            return "HTTP \(code)\(detail.map { ": \($0)" } ?? "")"
        case .decodingError(let error):
            return "Failed to parse response: \(error.localizedDescription)"
        case .pairingExpired:
            return "Pairing session expired. Please try again."
        case .pairingLocked:
            return "Pairing is locked. Please check your station."
        case .pairingThrottled:
            return "Too many pairing attempts. Please wait a few minutes and try again."
        case .invalidPIN:
            return "Invalid PIN. Please check and try again."
        case .notPaired:
            return "Device not paired. Please pair with a station first."
        case .networkUnavailable:
            return "Network unavailable. Please check your connection."
        case .authenticationFailed:
            return "Authentication failed. Try re-pairing your device."
        case .cryptoError(let msg):
            return "Cryptographic error: \(msg)"
        case .ipfsError(let msg):
            return "IPFS error: \(msg)"
        case .unknown(let msg):
            return msg
        }
    }
}
