import Foundation
import Observation

/// Every station this device is paired to, keyed by `stationUid`, plus which one
/// is currently active.
///
/// `credentials` still resolves to a single `DeviceCredentials` — the ACTIVE
/// station — so every existing call site (auth headers, endpoint, ML-KEM secret
/// key) keeps working unchanged. Only code that deliberately deals in *stations*
/// rather than *the station* touches `stations` / `activeStationUid`.
///
/// Storage (keychain item `Constants.credentialSetKey`) is a single JSON blob so
/// a station and the active selection are written atomically — a half-written
/// pair here would mean signing requests with one station's key against another
/// station's endpoint.
@Observable
final class CredentialStore {

    /// On-disk shape. `version` exists so a future format change can be told
    /// apart from a corrupt blob rather than guessed at.
    private struct StoredSet: Codable {
        var version: Int
        var stations: [DeviceCredentials]
        var activeStationUid: String?

        static let currentVersion = 2
    }

    private let keychain = KeychainService()

    /// Paired stations in the order they were added. Stable, so the switcher
    /// doesn't reshuffle under the user.
    private(set) var stations: [DeviceCredentials] = []

    /// Which station is acting. Persisted, so a relaunch comes back as the same
    /// identity the user left in.
    private(set) var activeStationUid: String?

    /// The active station's credentials.
    var credentials: DeviceCredentials? {
        guard !stations.isEmpty else { return nil }
        if let uid = activeStationUid,
           let match = stations.first(where: { $0.stationUid == uid }) {
            return match
        }
        // Defensive: an active uid that names no stored station would otherwise
        // read as "not paired" and bounce the user to onboarding.
        return stations.first
    }

    var hasPairedDevice: Bool { credentials != nil }
    var stationCount: Int { stations.count }

    init() {
        let loaded = Self.loadOrMigrate(keychain: keychain)
        self.stations = loaded.stations
        self.activeStationUid = loaded.activeStationUid ?? loaded.stations.first?.stationUid
    }

    /// A specific station, by uid. For work that was started as one station and
    /// must not land on another if the user switched meanwhile.
    func station(uid: String) -> DeviceCredentials? {
        stations.first { $0.stationUid == uid }
    }

    // MARK: - Mutation

    /// Add a newly paired station and make it active.
    ///
    /// Re-pairing a station this device already knows replaces that entry rather
    /// than adding a duplicate: the fresh ML-KEM/ML-DSA keypair minted by the
    /// pairing run is the one the station now has on file, so the old one is
    /// dead weight that would only produce failing signatures.
    /// Storing does NOT switch the app over to the new station when one is
    /// already active. Activation is a separate step the caller takes once it has
    /// dropped the previous station's derived state (`AppEnvironment.didAddStation`).
    /// Activating here instead left a window — pairing succeeds, the success
    /// screen sits for over a second — in which the app signed requests as the
    /// new station while still holding the previous one's profile, feed and
    /// recovered symmetric keys. First-run pairing has no such state, so it
    /// activates immediately.
    func store(_ creds: DeviceCredentials) throws {
        var next = stations
        if let idx = next.firstIndex(where: { $0.stationUid == creds.stationUid }) {
            next[idx] = creds
        } else {
            next.append(creds)
        }
        let isFirstStation = stations.isEmpty
        try persist(stations: next, active: isFirstStation ? creds.stationUid : activeStationUid)
    }

    /// Switch which station is acting. Callers are responsible for dropping the
    /// derived state that belonged to the previous one (see `AppEnvironment`).
    func setActive(stationUid: String) throws {
        guard stations.contains(where: { $0.stationUid == stationUid }) else { return }
        guard stationUid != activeStationUid else { return }
        try persist(stations: stations, active: stationUid)
    }

    /// Update a station's endpoint (e.g. after IPNS re-discovery).
    ///
    /// `stationUid` defaults to the active station, but recovery that began
    /// before a switch must name the station it started for — otherwise a
    /// resolved URL for station A lands on station B's record.
    func updateEndpoint(_ newEndpoint: String, forStationUid stationUid: String? = nil) throws {
        guard let target = stationUid ?? credentials?.stationUid,
              let idx = stations.firstIndex(where: { $0.stationUid == target }) else { return }
        guard stations[idx].stationEndpoint != newEndpoint else { return } // No change
        print("[CipherFrame] Updating station endpoint: \(stations[idx].stationEndpoint) → \(newEndpoint)")
        var next = stations
        next[idx].stationEndpoint = newEndpoint
        try persist(stations: next, active: activeStationUid)
    }

    /// Forget one station's keys. The next station in the list takes over when
    /// the removed one was active; removing the last leaves the device unpaired.
    func remove(stationUid: String) throws {
        let next = stations.filter { $0.stationUid != stationUid }
        let stillValid = activeStationUid.map { uid in next.contains { $0.stationUid == uid } } ?? false
        try persist(stations: next, active: stillValid ? activeStationUid : next.first?.stationUid)
    }

    // MARK: - Persistence

    private func persist(stations newStations: [DeviceCredentials], active: String?) throws {
        guard !newStations.isEmpty else {
            try keychain.delete(key: Constants.credentialSetKey)
            // Belt and braces: if a migration ever left the pre-multi-station item
            // behind, signing out must not leave usable keys in the keychain.
            try keychain.delete(key: Constants.credentialsKey)
            stations = []
            activeStationUid = nil
            return
        }

        let resolvedActive = newStations.contains { $0.stationUid == active }
            ? active
            : newStations.first?.stationUid

        let set = StoredSet(version: StoredSet.currentVersion,
                            stations: newStations,
                            activeStationUid: resolvedActive)
        let data = try JSONEncoder().encode(set)
        try keychain.save(key: Constants.credentialSetKey, data: data)

        // Only mirror into memory once the keychain took it — otherwise the UI
        // would show a pairing that isn't on disk.
        stations = newStations
        activeStationUid = resolvedActive
    }

    // MARK: - Load + migration

    private static func loadOrMigrate(keychain: KeychainService) -> (stations: [DeviceCredentials], activeStationUid: String?) {
        // 1. Already migrated (the normal path from the second launch onwards).
        if let data = try? keychain.load(key: Constants.credentialSetKey),
           let set = try? JSONDecoder().decode(StoredSet.self, from: data),
           !set.stations.isEmpty {
            // A legacy item sitting next to a good set is the residue of a
            // migration that wrote the new format and then failed to clean up.
            if let legacy = try? keychain.load(key: Constants.credentialsKey), !legacy.isEmpty {
                try? keychain.delete(key: Constants.credentialsKey)
                print("[CipherFrame] Removed leftover single-station keychain item.")
            }
            return (set.stations, set.activeStationUid)
        }

        // 2. Pre-multi-station install: seed the one paired station as the first
        //    member of the set. Anything that fails below must leave the user
        //    paired — a lost keychain item here is unrecoverable key material.
        guard let legacyData = try? keychain.load(key: Constants.credentialsKey),
              let legacy = try? JSONDecoder().decode(DeviceCredentials.self, from: legacyData) else {
            return ([], nil)
        }

        print("[CipherFrame] Migrating single-station credentials into the station set…")
        let seeded = StoredSet(version: StoredSet.currentVersion,
                               stations: [legacy],
                               activeStationUid: legacy.stationUid)
        do {
            try keychain.save(key: Constants.credentialSetKey, data: JSONEncoder().encode(seeded))

            // Read back through the same path the app will use on every later
            // launch. A write that can't be read is not a migration, and the old
            // item is the only other copy of these keys.
            guard let verifyData = try keychain.load(key: Constants.credentialSetKey),
                  let verified = try? JSONDecoder().decode(StoredSet.self, from: verifyData),
                  verified.stations == [legacy],
                  verified.activeStationUid == legacy.stationUid else {
                throw KeychainError.decodingFailed
            }

            try keychain.delete(key: Constants.credentialsKey)
            print("[CipherFrame] Migration complete: 1 station, legacy item removed.")
        } catch {
            // Keep the legacy item AND stay paired in memory. Next launch retries;
            // until then the app runs from the credentials we just read.
            print("[CipherFrame] Migration could not be verified (\(error.localizedDescription)) — keeping the existing credentials and retrying next launch.")
        }
        return ([legacy], legacy.stationUid)
    }
}
