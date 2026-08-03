import Foundation
import Observation
import UIKit

@Observable
final class OnboardingViewModel {
    enum State: Equatable {
        case enterURL
        case connecting
        case enterPIN(pairingId: String, expiresAt: Date)
        case verifying
        case success
        case error(String)

        static func == (lhs: State, rhs: State) -> Bool {
            switch (lhs, rhs) {
            case (.enterURL, .enterURL),
                 (.connecting, .connecting),
                 (.verifying, .verifying),
                 (.success, .success):
                return true
            case (.enterPIN(let a, _), .enterPIN(let b, _)):
                return a == b
            case (.error(let a), .error(let b)):
                return a == b
            default:
                return false
            }
        }
    }

    var state: State = .enterURL
    var stationURL: String = ""
    var pin: String = ""

    /// The station this run paired with, set alongside `.success`.
    ///
    /// Needed because adding a station no longer activates it — the caller has to
    /// name which one to switch to after it has cleared the previous station's
    /// state, and `credentialStore.credentials` still points at the old one.
    private(set) var pairedStationUid: String?

    // Stored during the connect phase, used during confirm.
    // Two keypairs: ML-KEM-768 (content) + ML-DSA-65 (auth).
    private var generatedMlkemSkHex: String = ""
    private var generatedMlkemPkHex: String = ""
    private var generatedMldsaSkHex: String = ""
    private var generatedMldsaPkHex: String = ""
    private var generatedDeviceUid: String = ""
    private var stationProfile: StationProfile?

    private let api: CipherAPIClient
    private let crypto: CipherCrypto
    private let credentialStore: CredentialStore

    init(api: CipherAPIClient, crypto: CipherCrypto, credentialStore: CredentialStore) {
        self.api = api
        self.crypto = crypto
        self.credentialStore = credentialStore
    }

    func connect() async {
        state = .connecting

        // Normalize URL
        var url = stationURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !url.hasPrefix("http://") && !url.hasPrefix("https://") {
            url = "https://" + url
        }
        if url.hasSuffix("/") {
            url = String(url.dropLast())
        }

        do {
            // 1. Health check
            _ = try await api.health(stationURL: url)

            // 2. Fetch station profile
            let profile = try await api.profile(stationURL: url)
            self.stationProfile = profile

            // 3. Generate device keypairs: ML-KEM-768 (content) + ML-DSA-65 (auth)
            let mlkem = crypto.generateMLKEMKeypair()
            let mldsa = crypto.generateMLDSAKeypair()
            self.generatedMlkemPkHex = mlkem.publicKey
            self.generatedMlkemSkHex = mlkem.secretKey
            self.generatedMldsaPkHex = mldsa.publicKey
            self.generatedMldsaSkHex = mldsa.secretKey

            // 4. Generate device UID
            let deviceName = await UIDevice.current.name
                .replacingOccurrences(of: " ", with: "-")
                .prefix(20)
            let shortId = UUID().uuidString.prefix(8)
            self.generatedDeviceUid = "\(deviceName)-\(shortId)"

            // 5. Initiate pairing (send both public keys)
            let pairingResponse = try await api.delegateStart(
                stationURL: url,
                deviceUid: generatedDeviceUid,
                mlkemPublicKey: generatedMlkemPkHex,
                mldsaPublicKey: generatedMldsaPkHex
            )

            let expiresAt = Date().addingTimeInterval(TimeInterval(pairingResponse.expiresInSeconds))
            state = .enterPIN(pairingId: pairingResponse.pairingId, expiresAt: expiresAt)

        } catch {
            state = .error(error.localizedDescription)
        }
    }

    func confirmPIN() async {
        guard case .enterPIN(let pairingId, _) = state else { return }
        state = .verifying

        // Normalize URL
        var url = stationURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !url.hasPrefix("http://") && !url.hasPrefix("https://") {
            url = "https://" + url
        }
        if url.hasSuffix("/") {
            url = String(url.dropLast())
        }

        do {
            let confirmResponse = try await api.delegateConfirm(
                stationURL: url,
                pairingId: pairingId,
                pin: pin
            )

            guard let profile = stationProfile else {
                state = .error("Station profile not available")
                return
            }

            let credentials = DeviceCredentials(
                mlkemSkHex: generatedMlkemSkHex,
                mlkemPkHex: generatedMlkemPkHex,
                mldsaSkHex: generatedMldsaSkHex,
                mldsaPkHex: generatedMldsaPkHex,
                deviceUid: confirmResponse.deviceUid,
                stationUid: profile.uid,
                stationMlkemPkHex: profile.mlkemPublicKey,
                stationEndpoint: url,
                ipfsPeerId: profile.ipfsPeerId,
                ipnsName: profile.ipnsName
            )

            try credentialStore.store(credentials)
            pairedStationUid = profile.uid
            state = .success

            // Clear sensitive key material from memory
            generatedMlkemSkHex = ""
            generatedMlkemPkHex = ""
            generatedMldsaSkHex = ""
            generatedMldsaPkHex = ""

        } catch {
            state = .error(error.localizedDescription)
        }
    }

    func reset() {
        state = .enterURL
        stationURL = ""
        pin = ""
        generatedMlkemSkHex = ""
        generatedMlkemPkHex = ""
        generatedMldsaSkHex = ""
        generatedMldsaPkHex = ""
        generatedDeviceUid = ""
        stationProfile = nil
    }
}
