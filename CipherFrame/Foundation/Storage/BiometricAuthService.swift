import Foundation
import LocalAuthentication

enum BiometricType {
    case faceID
    case touchID
    case none
}

struct BiometricAuthService {
    private static let enabledKey = "biometric_lock_enabled"

    /// The biometric hardware type on this device (even if not enrolled).
    static var deviceBiometricType: BiometricType {
        let context = LAContext()
        // Call canEvaluatePolicy to populate biometryType, ignore the result
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        default: return .none
        }
    }

    /// Whether biometrics can actually be used right now (enrolled & available).
    static var isBiometricAvailable: Bool {
        let context = LAContext()
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    static var biometricName: String {
        switch deviceBiometricType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .none: return "Biometrics"
        }
    }

    static var biometricIcon: String {
        switch deviceBiometricType {
        case .faceID: return "faceid"
        case .touchID: return "touchid"
        case .none: return "lock.fill"
        }
    }

    static func authenticate() async -> Bool {
        let context = LAContext()
        context.localizedCancelTitle = "Use Passcode"

        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else {
            return false
        }

        do {
            return try await context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: "Unlock CipherFrame"
            )
        } catch {
            return false
        }
    }
}
