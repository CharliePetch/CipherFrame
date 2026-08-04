import Foundation
import Observation

/// Central dependency container + session state for CipherFrame.
///
/// Owns the post-quantum crypto, the paired-station credential store, the
/// authenticated API client, and the IPFS gateway. Also holds light session
/// state: the biometric lock flag and a cached copy of the owner's own profile.
///
/// "Session" here means *one station*. The device can be paired to several; the
/// active one supplies the identity every request is signed with, and everything
/// derived from it (profile, feed, decrypted media) is torn down on a switch —
/// see `switchStation(to:)`.
@Observable
@MainActor
final class AppEnvironment {
    let crypto: CipherCrypto
    let credentialStore: CredentialStore
    let api: CipherAPIClient
    let gateway: IPFSGateway
    let decryptor: PostDecryptor
    let media: MediaStore

    /// True while the app is locked behind biometrics (only meaningful when paired).
    var isLocked: Bool

    /// The owner's own station identity (uid/endpoint/counts), refreshed from the station.
    var myProfile: StationProfile?

    /// The owner's own Instagram-style profile (name/bio/avatar/privacy), read
    /// from the manifest (clients.cipherframe.profile).
    var myClientProfile: CipherClientProfile?

    /// Identity of the main view tree. Changing it on a station switch discards
    /// every view model hanging off `@State`, which is where the feed, profile
    /// and settings keep the previous station's content.
    private(set) var sessionId = UUID()

    /// Bumped on every switch. Async work captures it before its first `await`
    /// and drops its result if the session moved on, so a slow response from
    /// station A cannot land in station B's UI.
    private(set) var sessionEpoch = 0

    /// The owner station uid — the identity every authored post + envelope is keyed to.
    var myUid: String? { credentialStore.credentials?.stationUid }

    var isPaired: Bool { credentialStore.hasPairedDevice }

    /// Every paired station, for the switcher.
    var stations: [DeviceCredentials] { credentialStore.stations }

    init() {
        let crypto = CipherCrypto()
        let store = CredentialStore()
        let gateway = IPFSGateway()
        let api = CipherAPIClient(crypto: crypto, credentialStore: store)
        api.ipfsGateway = gateway
        // …and back the other way, so the gateway can serve a paired station's own
        // content from that station instead of sending a public gateway off to
        // find it. Weak on the gateway's side, so this pair does not leak.
        gateway.stationContent = api

        let decryptor = PostDecryptor(api: api, gateway: gateway, crypto: crypto, credentialStore: store)

        self.crypto = crypto
        self.credentialStore = store
        self.gateway = gateway
        self.api = api
        self.decryptor = decryptor
        self.media = MediaStore(decryptor: decryptor)

        // Start locked only if paired AND biometric lock is enabled.
        self.isLocked = store.hasPairedDevice && BiometricAuthService.isEnabled

        // Caches written by pre-multi-station builds sit at global paths that no
        // longer belong to anyone; drop them before anything reads them.
        StationScope.purgeLegacyGlobalArtifacts()
        media.activate(stationUid: store.credentials?.stationUid)
    }

    func makeOnboardingViewModel() -> OnboardingViewModel {
        OnboardingViewModel(api: api, crypto: crypto, credentialStore: credentialStore)
    }

    /// Pull the owner's own station identity + manifest profile.
    func refreshOwnProfile() async {
        guard let creds = credentialStore.credentials else { return }
        let stationUid = creds.stationUid
        let epoch = sessionEpoch
        do {
            let profile = try await api.profile(stationURL: creds.stationEndpoint)
            guard isCurrent(epoch: epoch, stationUid: stationUid) else { return }
            myProfile = profile

            if let cid = profile.resolvedManifestCid,
               let manifest = try? await gateway.fetchJSON(cid: cid, as: CipherManifest.self) {
                guard isCurrent(epoch: epoch, stationUid: stationUid) else { return }
                myClientProfile = manifest.clientProfile()
                // Remember what this station calls itself, so the switcher can
                // name it while the user is acting as a different one.
                StationLabelStore.setName(myClientProfile?.bestName(fallbackUid: stationUid), for: stationUid)
            }
        } catch {
            print("[CipherFrame] refreshOwnProfile failed: \(error.localizedDescription)")
        }
    }

    /// Whether work started for `stationUid` at `epoch` may still write to shared state.
    private func isCurrent(epoch: Int, stationUid: String) -> Bool {
        epoch == sessionEpoch && credentialStore.credentials?.stationUid == stationUid
    }

    // MARK: - Stations

    var activeStationUid: String? { credentialStore.credentials?.stationUid }

    /// Human-readable name for a station in the switcher: what it publishes if we
    /// have ever seen it, else a shortened uid.
    func displayName(for station: DeviceCredentials) -> String {
        if station.stationUid == activeStationUid,
           let name = myClientProfile?.bestName(fallbackUid: station.stationUid), !name.isEmpty {
            return name
        }
        return StationLabelStore.name(for: station.stationUid) ?? StationScope.shortUid(station.stationUid)
    }

    /// Second line in the switcher. Two stations can publish the same display
    /// name, so the uid goes here — unless the name IS the uid already, in which
    /// case repeating it would just be noise.
    func subtitle(for station: DeviceCredentials) -> String {
        let host = URL(string: station.stationEndpoint)?.host ?? station.stationEndpoint
        let short = StationScope.shortUid(station.stationUid)
        return displayName(for: station) == short ? host : "\(short) · \(host)"
    }

    /// Act as a different paired station.
    func switchStation(to stationUid: String) {
        guard stationUid != activeStationUid,
              credentialStore.station(uid: stationUid) != nil else { return }
        try? credentialStore.setActive(stationUid: stationUid)
        resetDerivedState()
    }

    /// Called after pairing added a station from inside the app (Settings →
    /// "Add another station"). `CredentialStore.store` already made it active.
    /// Finish adding a station: drop the previous station's derived state, THEN
    /// switch over. `CredentialStore.store` deliberately leaves the newly paired
    /// station inactive for exactly this reason — reversing the order signs as
    /// the new station while the old one's profile and keys are still loaded.
    func didAddStation(_ stationUid: String) {
        resetDerivedState()
        try? credentialStore.setActive(stationUid: stationUid)
    }

    /// Sign out of ONE station: forget its keys and delete everything it wrote to
    /// this device. Whatever is left takes over; removing the last one returns to
    /// onboarding.
    func signOutOfStation(_ stationUid: String) {
        let wasActive = stationUid == activeStationUid
        try? credentialStore.remove(stationUid: stationUid)

        StationScope.deleteAllData(for: stationUid)
        StationLabelStore.remove(stationUid)
        // Station responses are cached per absolute URL, so they can't be served
        // to another station — but they are this station's data, and it is gone.
        URLCache.shared.removeAllCachedResponses()

        if wasActive { resetDerivedState() }
        if !credentialStore.hasPairedDevice { isLocked = false }
    }

    /// Drop everything derived from the station we were acting as.
    private func resetDerivedState() {
        sessionEpoch &+= 1          // invalidates in-flight work started as the old station
        myProfile = nil
        myClientProfile = nil
        decryptor.reset()           // recovered symmetric keys
        media.activate(stationUid: activeStationUid)
        PublicImageCache.shared.clear()
        sessionId = UUID()          // rebuilds the view tree, discarding its view models
    }

    // MARK: - Follow graph helpers (shared by Profile + Explore)

    /// Follow a station: register the outbound relationship locally and send a
    /// follow request to its inbox so it can approve us (and seal envelopes to us).
    func follow(_ profile: StationProfile) async throws {
        _ = try await api.follow(
            uid: profile.uid,
            endpoint: profile.endpoint,
            mlkemPublicKey: profile.mlkemPublicKey,
            mldsaPublicKey: profile.mldsaPublicKey,
            ipnsId: profile.ipfsPeerId
        )
        if let creds = credentialStore.credentials {
            let device = InboxDevice(deviceUid: creds.deviceUid,
                                     mlkemPublicKey: creds.mlkemPkHex,
                                     mldsaPublicKey: creds.mldsaPkHex)
            _ = try? await api.sendFollowRequest(
                targetEndpoint: profile.endpoint,
                ownUid: creds.stationUid,
                devices: [device],
                ipnsId: creds.ipfsPeerId
            )
        }
    }

    func unfollow(_ uid: String) async throws {
        _ = try await api.unfollow(uid: uid)
    }

    func followingUids() async -> Set<String> {
        Set(((try? await api.listFollowing())?.following ?? []).map { $0.uid })
    }

    func lock() { if credentialStore.hasPairedDevice && BiometricAuthService.isEnabled { isLocked = true } }
    func unlock() { isLocked = false }
}
