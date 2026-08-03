import Foundation

/// Where a station's on-disk data lives, and what to call it in the UI.
///
/// Everything CipherFrame writes that came off a station — decrypted media,
/// recovered symmetric keys, thumbnails — is derived from ONE station's
/// identity. Before multi-station these all sat at fixed global paths keyed by
/// `postCid` alone, which with two paired stations means station A's plaintext
/// stays readable while acting as B, and a prune run against B's manifest
/// deletes A's entries. Every such path now hangs off `directoryName(for:)`.
enum StationScope {

    /// A filesystem-safe directory name for a station uid.
    ///
    /// Station uids are UUIDs today, so this is a passthrough in practice; the
    /// filter is here so a future uid format can't produce a path separator.
    static func directoryName(for stationUid: String) -> String {
        let safe = stationUid.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return safe.isEmpty ? "station" : String(safe.prefix(64))
    }

    /// Caches/cipher_station/<uid>/ — regenerable artifacts (iOS may evict them).
    static func cacheDirectory(for stationUid: String) -> URL {
        let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("cipher_station", isDirectory: true)
        return ensured(root.appendingPathComponent(directoryName(for: stationUid), isDirectory: true))
    }

    /// tmp/cipher_station/<uid>/ — decrypted media handed to AVPlayer.
    static func temporaryDirectory(for stationUid: String) -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cipher_station", isDirectory: true)
        return ensured(root.appendingPathComponent(directoryName(for: stationUid), isDirectory: true))
    }

    /// Documents/CipherDownloads/<uid>/ — files the user deliberately saved.
    static func downloadsDirectory(for stationUid: String) -> URL {
        let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            .appendingPathComponent("CipherDownloads", isDirectory: true)
        return ensured(root.appendingPathComponent(directoryName(for: stationUid), isDirectory: true))
    }

    /// Delete everything one station has written. Called when it is unpaired —
    /// signing out of a station must not leave its plaintext on the device.
    static func deleteAllData(for stationUid: String) {
        let name = directoryName(for: stationUid)
        let fm = FileManager.default
        let roots = [
            fm.urls(for: .cachesDirectory, in: .userDomainMask).first!.appendingPathComponent("cipher_station", isDirectory: true),
            fm.temporaryDirectory.appendingPathComponent("cipher_station", isDirectory: true),
            fm.urls(for: .documentDirectory, in: .userDomainMask).first!.appendingPathComponent("CipherDownloads", isDirectory: true)
        ]
        for root in roots {
            try? fm.removeItem(at: root.appendingPathComponent(name, isDirectory: true))
        }
    }

    /// Remove the global, station-less artifacts written by builds before this
    /// one. They belong to whichever station was paired at the time and there is
    /// no way to attribute them now, so the safe reading is "stale plaintext at a
    /// shared path" — delete rather than adopt.
    static func purgeLegacyGlobalArtifacts() {
        let fm = FileManager.default
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first!
        try? fm.removeItem(at: caches.appendingPathComponent("cipher_post_cache.json"))
        try? fm.removeItem(at: caches.appendingPathComponent("cipher_thumbnails", isDirectory: true))

        let tmp = fm.temporaryDirectory
        let stale = (try? fm.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil)) ?? []
        for url in stale where url.lastPathComponent.hasPrefix("cipher_video_") {
            try? fm.removeItem(at: url)
        }
    }

    /// Short, stable label for a uid when nothing more human-readable is known.
    static func shortUid(_ uid: String) -> String {
        uid.count > 12 ? String(uid.prefix(6)) + "…" + String(uid.suffix(4)) : uid
    }

    private static func ensured(_ url: URL) -> URL {
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }
}

/// Remembered display names for paired stations.
///
/// The switcher has to name a station the user is *not* currently acting as, and
/// the only place a name exists is that station's manifest — which needs its
/// keys to fetch. So the name is cached the first time we're acting as it, and
/// the shortened uid stands in until then. Public profile chrome only: no keys,
/// no content.
enum StationLabelStore {
    private static let key = "station_display_names"

    static func name(for stationUid: String) -> String? {
        let map = UserDefaults.standard.dictionary(forKey: key) as? [String: String]
        let name = map?[stationUid]
        return (name?.isEmpty == false) ? name : nil
    }

    static func setName(_ name: String?, for stationUid: String) {
        var map = (UserDefaults.standard.dictionary(forKey: key) as? [String: String]) ?? [:]
        if let name, !name.isEmpty {
            guard map[stationUid] != name else { return }
            map[stationUid] = name
        } else {
            guard map[stationUid] != nil else { return }
            map.removeValue(forKey: stationUid)
        }
        UserDefaults.standard.set(map, forKey: key)
    }

    static func remove(_ stationUid: String) { setName(nil, for: stationUid) }
}
