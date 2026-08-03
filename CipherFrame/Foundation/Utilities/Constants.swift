import Foundation

enum Constants {
    static let clientName = "cipherframe"
    static let clientVersion = "1.0.0"
    static let defaultIPFSGateway = "https://ipfs.io/ipfs/"
    static let maxConcurrentRewraps = 5
    static let pairingTimeoutSeconds = 300
    static let authTimestampSkewSeconds: TimeInterval = 60
    static let keychainService = "com.cipherframe.credentials"
    /// Pre-multi-station keychain item: exactly one `DeviceCredentials`. Read once
    /// at first launch of a multi-station build and migrated into the set below;
    /// see `CredentialStore.loadOrMigrate`. Never written again.
    static let credentialsKey = "device_credentials"
    /// Every paired station, keyed by `station_uid`, plus which one is active.
    static let credentialSetKey = "device_credential_set"
    static let gatewayURLKey = "ipfs_gateway_url"
}
