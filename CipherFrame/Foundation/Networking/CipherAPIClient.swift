import Foundation
import Observation

@Observable
final class CipherAPIClient {
    private let session: URLSession
    private let crypto: CipherCrypto
    private let credentialStore: CredentialStore
    private let jsonDecoder: JSONDecoder
    var ipfsGateway: IPFSGateway?

    /// Track whether we're already attempting endpoint recovery to prevent loops
    private var isRecoveringEndpoint = false

    init(crypto: CipherCrypto, credentialStore: CredentialStore) {
        self.crypto = crypto
        self.credentialStore = credentialStore
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 120  // Station blocks on IPNS publish which can take 60s+
        config.timeoutIntervalForResource = 300
        // Station traffic is never disk-cached. URLCache keys on the absolute URL
        // alone, so it is the one store that cannot be namespaced per station:
        // two stations behind the same host:port (two local nodes, a reused
        // tunnel hostname) would share entries. Flushing on sign-out was not
        // enough — it left switch unguarded — and nothing here benefits from HTTP
        // caching, since the app keeps its own per-station caches. IPFSGateway
        // has a separate session and keeps caching for content-addressed fetches.
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: config)
        self.jsonDecoder = JSONDecoder()
    }

    // MARK: - Unauthenticated Endpoints

    func health(stationURL: String) async throws -> String {
        let url = try buildURL(base: stationURL, path: "/health")
        let (data, response) = try await session.data(from: url)
        try validateResponse(response)
        return String(data: data, encoding: .utf8) ?? "unknown"
    }

    func profile(stationURL: String) async throws -> StationProfile {
        do {
            let url = try buildURL(base: stationURL, path: "/profile")
            let (data, response) = try await session.data(from: url)
            try validateResponse(response)
            return try decode(StationProfile.self, from: data)
        } catch {
            // If this is the stored endpoint and it failed, try IPNS recovery.
            // Scoped to the station this call was made for: the user may switch
            // stations while the lookup is in flight, and the recovered URL
            // belongs to the one we started with, not to whoever is active now.
            if isConnectionError(error) && !isRecoveringEndpoint,
               let creds = credentialStore.credentials,
               stationURL == creds.stationEndpoint {
                let stationUid = creds.stationUid
                print("[CipherFrame] Profile fetch failed — attempting IPNS endpoint recovery...")
                if await recoverEndpointViaIPNS(forStationUid: stationUid),
                   let newEndpoint = credentialStore.station(uid: stationUid)?.stationEndpoint {
                    let url = try buildURL(base: newEndpoint, path: "/profile")
                    let (data, response) = try await session.data(from: url)
                    try validateResponse(response)
                    return try decode(StationProfile.self, from: data)
                }
            }
            throw error
        }
    }

    func fetchStorage(stationURL: String) async throws -> StorageInfo {
        let url = try buildURL(base: stationURL, path: "/storage")
        let (data, response) = try await session.data(from: url)
        try validateResponse(response)
        return try decode(StorageInfo.self, from: data)
    }

    func delegateStart(stationURL: String, deviceUid: String, mlkemPublicKey: String, mldsaPublicKey: String) async throws -> PairingStartResponse {
        let url = try buildURL(base: stationURL, path: "/delegate/start")
        let payload = PairingStartRequest(deviceUid: deviceUid, mlkemPublicKey: mlkemPublicKey, mldsaPublicKey: mldsaPublicKey)
        let bodyData = try JSONEncoder().encode(payload)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = bodyData

        let (data, response) = try await session.data(for: request)
        try validateResponse(response)
        return try decode(PairingStartResponse.self, from: data)
    }

    func delegateConfirm(stationURL: String, pairingId: String, pin: String) async throws -> PairingConfirmResponse {
        let url = try buildURL(base: stationURL, path: "/delegate/confirm")
        let payload = PairingConfirmRequest(pairingId: pairingId, pin: pin)
        let bodyData = try JSONEncoder().encode(payload)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = bodyData

        let (data, response) = try await session.data(for: request)
        let httpResponse = response as? HTTPURLResponse

        // The PQ station returns 429 when pairing is globally rate-limited, and
        // 400 (with a detail string) for invalid PIN / expired / locked sessions.
        if httpResponse?.statusCode == 429 {
            throw APIError.pairingThrottled
        }
        if httpResponse?.statusCode == 400 {
            let detail = (String(data: data, encoding: .utf8) ?? "").lowercased()
            if detail.contains("expired") {
                throw APIError.pairingExpired
            }
            if detail.contains("locked") {
                throw APIError.pairingLocked
            }
            throw APIError.invalidPIN
        }

        try validateResponse(response)
        return try decode(PairingConfirmResponse.self, from: data)
    }

    // MARK: - Authenticated Endpoints

    func createPost(fileData: Data, filename: String, mimeType: String, metadata: [String: Any]?, client: String = Constants.clientName, audienceMode: String = "self", audienceUids: [String]? = nil) async throws -> PostUploadResponse {
        guard let credentials = credentialStore.credentials else { throw APIError.notPaired }

        var builder = MultipartFormBuilder()

        if audienceMode == "public" {
            // Public posts are never encrypted — uploaded as-is, readable by anyone.
            builder.addFile(name: "file", filename: filename, mimeType: mimeType, data: fileData)
            if let metadata = metadata {
                let metadataData = try JSONSerialization.data(withJSONObject: metadata)
                let metadataString = String(data: metadataData, encoding: .utf8) ?? "{}"
                builder.addField(name: "metadata", value: metadataString)
            }
        } else {
            // Encrypt on-device before anything crosses the network: the station
            // only ever receives ciphertext plus a small ML-KEM-sealed key
            // envelope (self_envelope), never plaintext content or a key sent
            // outside a post-quantum-wrapped channel. This is what closes the
            // harvest-now-decrypt-later gap that plaintext-over-classical-TLS
            // would otherwise leave open — see PROTOCOL.md's Upload Encryption
            // section.
            guard let symKey = crypto.generateSymmetricKey(),
                  let encryptedFile = crypto.secretBoxEncrypt(plaintext: fileData, key: symKey),
                  let selfEnvelope = crypto.sealKey(symKey, forRecipientPublicKeyHex: credentials.stationMlkemPkHex) else {
                throw APIError.cryptoError("Failed to encrypt post client-side")
            }

            builder.addFile(name: "file", filename: filename, mimeType: mimeType, data: encryptedFile)

            if let metadata = metadata {
                let metadataData = try JSONSerialization.data(withJSONObject: metadata)
                guard let metadataHex = crypto.secretBoxEncryptHex(plaintext: metadataData, key: symKey) else {
                    throw APIError.cryptoError("Failed to encrypt post metadata client-side")
                }
                builder.addField(name: "metadata", value: metadataHex)
            }

            builder.addField(name: "self_envelope", value: selfEnvelope)
        }

        // Client identifier — tells the station which manifest namespace to file this post under
        builder.addField(name: "client", value: client)

        // Audience control — default "self" for Drive (owner + delegates only)
        builder.addField(name: "audience_mode", value: audienceMode)
        if let uids = audienceUids, !uids.isEmpty {
            let uidsJSON = (try? JSONSerialization.data(withJSONObject: uids))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
            builder.addField(name: "audience_uids", value: uidsJSON)
        }

        let contentType = builder.contentType
        let bodyData = builder.finalize()

        let path = "/post"
        let authBuilder = AuthHeaderBuilder(crypto: crypto, credentials: credentials)
        guard let headers = authBuilder.buildHeaders(method: "POST", path: path, bodyData: bodyData) else {
            throw APIError.authenticationFailed
        }

        let url = try buildURL(base: credentials.stationEndpoint, path: path)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = bodyData

        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        print("[CipherFrame] POST \(url.absoluteString) body=\(bodyData.count) bytes")
        print("[CipherFrame] Auth headers: uid=\(credentials.stationUid), device=\(credentials.deviceUid), ts=\(headers["x-cipher-ts"] ?? "?")")

        let (data, response) = try await session.data(for: request)
        try validateResponse(response, responseBody: data)
        return try decode(PostUploadResponse.self, from: data)
    }

    func deletePost(postCid: String, client: String = Constants.clientName) async throws -> PostDeleteResponse {
        let payload: [String: String] = [
            "post_cid": postCid,
            "client": client
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: payload)

        print("[CipherFrame] DELETE post \(postCid) from client '\(client)'")
        return try await authenticatedPost(path: "/post/delete", body: bodyData)
    }

    func fetchFollowers() async throws -> FollowersListResponse {
        guard let credentials = credentialStore.credentials else { throw APIError.notPaired }

        let authBuilder = AuthHeaderBuilder(crypto: crypto, credentials: credentials)
        // GET request — body is empty, so SHA256 is of empty data
        guard let headers = authBuilder.buildHeaders(method: "GET", path: "/followers", bodyData: Data()) else {
            throw APIError.authenticationFailed
        }

        let url = try buildURL(base: credentials.stationEndpoint, path: "/followers")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"

        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        print("[CipherFrame] GET \(url.absoluteString)")
        let (data, response) = try await session.data(for: request)
        try validateResponse(response, responseBody: data)
        return try decode(FollowersListResponse.self, from: data)
    }

    func sharePost(postCid: String, audienceMode: String, audienceUids: [String]?, client: String = Constants.clientName) async throws -> SharePostResponse {
        var payload: [String: Any] = [
            "post_cid": postCid,
            "audience_mode": audienceMode,
            "client": client
        ]
        if let uids = audienceUids {
            payload["audience_uids"] = uids
        }
        let bodyData = try JSONSerialization.data(withJSONObject: payload)

        print("[CipherFrame] SHARE post \(postCid) mode=\(audienceMode) uids=\(audienceUids ?? [])")
        return try await authenticatedPost(path: "/post/share", body: bodyData)
    }

    func rewrap(postCid: String, envelopesCid: String) async throws -> RewrapResponse {
        guard let credentials = credentialStore.credentials else { throw APIError.notPaired }

        let payload: [String: String] = [
            "uid": credentials.stationUid,
            "device_uid": credentials.deviceUid,
            "post_cid": postCid,
            "envelopes_cid": envelopesCid
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: payload)

        return try await authenticatedPost(path: "/rewrap", body: bodyData)
    }

    func follow(uid: String, endpoint: String, mlkemPublicKey: String, mldsaPublicKey: String? = nil, ipnsId: String? = nil) async throws -> FollowResponse {
        var payload: [String: String] = [
            "uid": uid,
            "endpoint": endpoint,
            "mlkem_public_key": mlkemPublicKey
        ]
        if let mldsaPublicKey = mldsaPublicKey {
            payload["mldsa_public_key"] = mldsaPublicKey
        }
        if let ipnsId = ipnsId {
            payload["ipns_id"] = ipnsId
        }
        let bodyData = try JSONSerialization.data(withJSONObject: payload)
        return try await authenticatedPost(path: "/follow", body: bodyData)
    }

    func unfollow(uid: String) async throws -> UnfollowResponse {
        let payload: [String: String] = ["uid": uid]
        let bodyData = try JSONSerialization.data(withJSONObject: payload)
        return try await authenticatedPost(path: "/unfollow", body: bodyData)
    }

    /// Send a follow request to another station's inbox (unauthenticated)
    func sendFollowRequest(
        targetEndpoint: String,
        ownUid: String,
        devices: [InboxDevice],
        ipnsId: String? = nil
    ) async throws -> InboxResponse {
        let url = try buildURL(base: targetEndpoint, path: "/inbox")

        var payload: [String: Any] = [
            "type": "follow_request",
            "uid": ownUid,
            "devices": devices.map { device -> [String: String] in
                var entry = [
                    "device_uid": device.deviceUid,
                    "mlkem_public_key": device.mlkemPublicKey,
                ]
                if let mldsa = device.mldsaPublicKey {
                    entry["mldsa_public_key"] = mldsa
                }
                return entry
            }
        ]
        if let ipnsId = ipnsId {
            payload["ipns_id"] = ipnsId
        }

        let bodyData = try JSONSerialization.data(withJSONObject: payload)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = bodyData

        let (data, response) = try await session.data(for: request)
        try validateResponse(response)
        return try decode(InboxResponse.self, from: data)
    }

    // MARK: - Content (owner-only)

    /// Fetch the raw bytes behind a CID from ONE named paired station.
    ///
    /// Why this exists: public gateways do not have the user's content, so asking
    /// one for a freshly-published CID makes it go find the blocks over bitswap
    /// from a station that may be thinly peered. For large blobs that reliably
    /// dies mid-body — measured against the live station, a 19 MB post CID
    /// returned HTTP 200 and then stopped after ~230 KB on three consecutive
    /// attempts, which reaches the user as "The network connection was lost."
    /// The station already has the content pinned. One authenticated hop to it
    /// needs no DHT, no bitswap, and no third party.
    ///
    /// `stationUid` names the station that PUBLISHED the cid, and everything here
    /// is read from that station's own record: its endpoint and its device
    /// keypair come from the same `station(uid:)` lookup, so they cannot drift
    /// apart. Deliberately NOT `credentialStore.credentials` — that is whichever
    /// station is currently active, and signing station A's request with station
    /// B's key is a request station A will (correctly) reject.
    ///
    /// Throws rather than falling back: the caller (`IPFSGateway.fetch`) owns the
    /// gateway fallback, so every failure here just means "ask a gateway".
    func fetchContent(cid: String, fromStationUid stationUid: String) async throws -> Data {
        guard let credentials = credentialStore.station(uid: stationUid) else {
            throw APIError.notPaired
        }
        // The cid is interpolated into the path we SIGN and the path we SEND, so
        // anything that could alter the path (a slash, a query, an escape) would
        // either break the signature or address a different route. Real CIDs are
        // base58/base32 — plain ASCII alphanumerics — so refuse the rest here and
        // let the caller fall back to a gateway.
        guard !cid.isEmpty, cid.count <= 128,
              cid.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
            throw APIError.invalidURL
        }

        let path = "/content/" + cid
        let endpoint = credentials.stationEndpoint

        // Headers are rebuilt per attempt on purpose: the station remembers
        // nonces and rejects a repeat, so a retry that reused them would be
        // turned away as a replay.
        func attempt() async throws -> Data {
            let authBuilder = AuthHeaderBuilder(crypto: crypto, credentials: credentials)
            guard let headers = authBuilder.buildHeaders(method: "GET", path: path, bodyData: Data()) else {
                throw APIError.authenticationFailed
            }
            var request = URLRequest(url: try buildURL(base: endpoint, path: path))
            request.httpMethod = "GET"
            request.timeoutInterval = 60
            for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }

            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw APIError.unknown("Invalid response type")
            }
            guard (200...299).contains(http.statusCode) else {
                // 404 means this station does not serve that cid; 401/403 mean it
                // will not serve it to us. Neither improves on a second ask, and
                // the caller has gateways to try.
                throw APIError.httpError(statusCode: http.statusCode, detail: nil)
            }
            return data
        }

        // One retry, and only for the exact failure this path exists to dodge: a
        // body that died in transit. A timeout or a dead host is answered faster
        // by a gateway than by waiting here again.
        do {
            return try await attempt()
        } catch let error as URLError where error.code == .networkConnectionLost {
            return try await attempt()
        }
    }

    // MARK: - Station Admin (owner-only)

    /// List follower devices awaiting the owner's approval (the follow-request inbox).
    func fetchPendingFollowers() async throws -> PendingFollowersResponse {
        guard let credentials = credentialStore.credentials else { throw APIError.notPaired }

        let authBuilder = AuthHeaderBuilder(crypto: crypto, credentials: credentials)
        guard let headers = authBuilder.buildHeaders(method: "GET", path: "/followers/pending", bodyData: Data()) else {
            throw APIError.authenticationFailed
        }

        let url = try buildURL(base: credentials.stationEndpoint, path: "/followers/pending")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        let (data, response) = try await session.data(for: request)
        try validateResponse(response, responseBody: data)
        return try decode(PendingFollowersResponse.self, from: data)
    }

    /// Approve a pending follower (omit deviceUid to approve all their devices).
    func approveFollower(uid: String, deviceUid: String? = nil) async throws -> AdminActionResponse {
        var payload: [String: String] = ["uid": uid]
        if let deviceUid = deviceUid { payload["device_uid"] = deviceUid }
        let bodyData = try JSONSerialization.data(withJSONObject: payload)
        return try await authenticatedPost(path: "/followers/approve", body: bodyData)
    }

    /// Reject a pending follower or revoke an existing one (omit deviceUid for all devices).
    func removeFollower(uid: String, deviceUid: String? = nil) async throws -> AdminActionResponse {
        var payload: [String: String] = ["uid": uid]
        if let deviceUid = deviceUid { payload["device_uid"] = deviceUid }
        let bodyData = try JSONSerialization.data(withJSONObject: payload)
        return try await authenticatedPost(path: "/followers/remove", body: bodyData)
    }

    // MARK: - Profile & Privacy (owner-only)

    /// Update the owner's public profile fields. Only non-nil fields are sent; the
    /// station leaves omitted keys unchanged and clears a field if "" is sent.
    func updateProfile(displayName: String?, username: String?, bio: String?, link: String?) async throws -> ProfileUpdateResponse {
        var payload: [String: String] = [:]
        if let displayName { payload["display_name"] = displayName }
        if let username { payload["username"] = username }
        if let bio { payload["bio"] = bio }
        if let link { payload["link"] = link }
        let bodyData = try JSONSerialization.data(withJSONObject: payload)
        return try await authenticatedPost(path: "/profile/update", body: bodyData)
    }

    /// Upload a public avatar image (plaintext IPFS blob, visible to all).
    func uploadAvatar(imageData: Data, filename: String = "avatar.jpg", mimeType: String = "image/jpeg") async throws -> AvatarUploadResponse {
        guard let credentials = credentialStore.credentials else { throw APIError.notPaired }

        var builder = MultipartFormBuilder()
        builder.addFile(name: "file", filename: filename, mimeType: mimeType, data: imageData)
        let contentType = builder.contentType
        let bodyData = builder.finalize()

        let path = "/profile/avatar"
        let authBuilder = AuthHeaderBuilder(crypto: crypto, credentials: credentials)
        guard let headers = authBuilder.buildHeaders(method: "POST", path: path, bodyData: bodyData) else {
            throw APIError.authenticationFailed
        }

        let url = try buildURL(base: credentials.stationEndpoint, path: path)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = bodyData
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }

        let (data, response) = try await session.data(for: request)
        try validateResponse(response, responseBody: data)
        return try decode(AvatarUploadResponse.self, from: data)
    }

    /// Flip the account between public and private. When going private, the
    /// station re-encrypts every public post into per-follower envelopes.
    func flipPrivacy(mode: String, audienceMode: String = "all", audienceUids: [String]? = nil, client: String = Constants.clientName) async throws -> PrivacyFlipResponse {
        var payload: [String: Any] = [
            "mode": mode,
            "audience_mode": audienceMode,
            "client": client
        ]
        if let audienceUids { payload["audience_uids"] = audienceUids }
        let bodyData = try JSONSerialization.data(withJSONObject: payload)
        return try await authenticatedPost(path: "/privacy/flip", body: bodyData)
    }

    /// List the stations this owner follows (owner-only).
    func listFollowing() async throws -> FollowingListResponse {
        guard let credentials = credentialStore.credentials else { throw APIError.notPaired }
        let authBuilder = AuthHeaderBuilder(crypto: crypto, credentials: credentials)
        guard let headers = authBuilder.buildHeaders(method: "GET", path: "/following", bodyData: Data()) else {
            throw APIError.authenticationFailed
        }
        let url = try buildURL(base: credentials.stationEndpoint, path: "/following")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }

        let (data, response) = try await session.data(for: request)
        try validateResponse(response, responseBody: data)
        return try decode(FollowingListResponse.self, from: data)
    }

    // MARK: - Private Helpers

    private func authenticatedPost<T: Decodable>(path: String, body: Data) async throws -> T {
        // Pinned to the station this call was issued as. Recovery and the retry
        // below both re-read the ACTIVE credentials, so without this a switch
        // during the (up to two minute) request would resend the body to a
        // different station, signed as that station.
        let stationUid = credentialStore.credentials?.stationUid
        do {
            return try await _authenticatedPost(path: path, body: body)
        } catch {
            // If this looks like a connection/DNS error, try IPNS recovery
            if isConnectionError(error), !isRecoveringEndpoint,
               let stationUid, credentialStore.credentials?.stationUid == stationUid {
                print("[CipherFrame] Connection failed (error: \(error)) — attempting IPNS endpoint recovery...")
                if await recoverEndpointViaIPNS(forStationUid: stationUid),
                   credentialStore.credentials?.stationUid == stationUid {
                    print("[CipherFrame] Endpoint recovered! Retrying request...")
                    // Brief delay to let the new tunnel stabilize
                    try? await Task.sleep(for: .seconds(2))
                    return try await _authenticatedPost(path: path, body: body)
                }
            }
            throw error
        }
    }

    private func _authenticatedPost<T: Decodable>(path: String, body: Data) async throws -> T {
        guard let credentials = credentialStore.credentials else { throw APIError.notPaired }

        let authBuilder = AuthHeaderBuilder(crypto: crypto, credentials: credentials)
        guard let headers = authBuilder.buildHeaders(method: "POST", path: path, bodyData: body) else {
            throw APIError.authenticationFailed
        }

        let url = try buildURL(base: credentials.stationEndpoint, path: path)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        print("[CipherFrame] POST \(url.absoluteString)")

        let (data, response) = try await session.data(for: request)
        try validateResponse(response, responseBody: data)
        return try decode(T.self, from: data)
    }

    // MARK: - IPNS Endpoint Recovery

    /// Check if an error is a connection/DNS failure (station URL no longer valid)
    private func isConnectionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        // NSURLErrorDomain connection errors
        let connectionCodes: Set<Int> = [
            NSURLErrorCannotFindHost,          // -1003: DNS lookup failed
            NSURLErrorCannotConnectToHost,     // -1004: Connection refused
            NSURLErrorNetworkConnectionLost,   // -1005: Connection lost
            NSURLErrorDNSLookupFailed,         // -11001: DNS lookup failed
            NSURLErrorNotConnectedToInternet,  // -1009: No internet
            NSURLErrorTimedOut,                // -1001: Timed out
            NSURLErrorSecureConnectionFailed,  // -1200: SSL error (expired cert from old tunnel)
        ]
        if nsError.domain == NSURLErrorDomain && connectionCodes.contains(nsError.code) {
            return true
        }
        // Also catch Cloudflare HTTP errors that indicate the old tunnel is gone
        // 502 = Bad Gateway, 503 = Service Unavailable, 521 = Web Server Down
        // 522 = Connection Timed Out, 523 = Origin Unreachable, 530 = Origin DNS Error
        if case APIError.httpError(let statusCode, _) = error, (520...530).contains(statusCode) || statusCode == 502 || statusCode == 503 {
            return true
        }
        return false
    }

    /// Resolve a station's current endpoint via IPNS and update its stored
    /// credentials. `stationUid` names the station this recovery is for, so the
    /// result can never be written onto a different one.
    private func recoverEndpointViaIPNS(forStationUid stationUid: String) async -> Bool {
        guard let gateway = ipfsGateway else {
            print("[CipherFrame] No IPFS gateway configured for endpoint recovery")
            return false
        }
        // Prefer the gateway-ready base36 IPNS name (k51…); fall back to the
        // base58 peer id for sessions paired before the station advertised it.
        guard let peerId = credentialStore.station(uid: stationUid)?.ipnsRecoveryName, !peerId.isEmpty else {
            print("[CipherFrame] No IPNS name stored — cannot recover endpoint")
            return false
        }

        isRecoveringEndpoint = true
        defer { isRecoveringEndpoint = false }

        do {
            // Resolve IPNS → public.json → extract new endpoint
            let publicJSON: StationProfile = try await gateway.resolveIPNS(peerId: peerId, as: StationProfile.self)
            let newEndpoint = publicJSON.endpoint

            guard !newEndpoint.isEmpty else {
                print("[CipherFrame] IPNS resolved but endpoint is empty")
                return false
            }

            let currentEndpoint = credentialStore.station(uid: stationUid)?.stationEndpoint ?? ""
            if newEndpoint == currentEndpoint {
                print("[CipherFrame] IPNS resolved same endpoint — no change")
                return false
            }

            // Verify the new endpoint is reachable
            print("[CipherFrame] IPNS resolved new endpoint: \(newEndpoint) — verifying...")
            _ = try await health(stationURL: newEndpoint)

            // Update stored credentials
            try credentialStore.updateEndpoint(newEndpoint, forStationUid: stationUid)
            print("[CipherFrame] Endpoint updated successfully to \(newEndpoint)")
            return true
        } catch {
            print("[CipherFrame] IPNS endpoint recovery failed: \(error)")
            return false
        }
    }

    private func buildURL(base: String, path: String) throws -> URL {
        var baseURL = base
        if baseURL.hasSuffix("/") {
            baseURL = String(baseURL.dropLast())
        }
        guard let url = URL(string: baseURL + path) else {
            throw APIError.invalidURL
        }
        return url
    }

    private func validateResponse(_ response: URLResponse, responseBody: Data? = nil) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw APIError.unknown("Invalid response type")
        }
        let statusCode = httpResponse.statusCode
        print("[CipherFrame] Response: HTTP \(statusCode)")
        guard (200...299).contains(statusCode) else {
            let detail = responseBody.flatMap { String(data: $0, encoding: .utf8) }
            print("[CipherFrame] Error body: \(detail ?? "nil")")
            throw APIError.httpError(statusCode: statusCode, detail: detail)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try jsonDecoder.decode(type, from: data)
        } catch {
            throw APIError.decodingError(error)
        }
    }
}
