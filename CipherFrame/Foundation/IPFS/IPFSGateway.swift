import Foundation
import Observation

@Observable
final class IPFSGateway {
    var gatewayBaseURL: String
    private let session: URLSession

    /// The station layer, used to serve content from the user's OWN stations
    /// before any public gateway is asked. Weak and observation-ignored because
    /// `CipherAPIClient` already holds this gateway (for IPNS endpoint recovery);
    /// a strong pair would keep both alive for the life of the process, and
    /// nothing in the UI observes it.
    @ObservationIgnored weak var stationContent: CipherAPIClient?

    init(gatewayBaseURL: String? = nil) {
        self.gatewayBaseURL = gatewayBaseURL
            ?? UserDefaults.standard.string(forKey: Constants.gatewayURLKey)
            ?? Constants.defaultIPFSGateway
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 300
        self.session = URLSession(configuration: config)
    }

    /// Errors that mean "the network hiccuped", not "this will never work".
    /// Worth another attempt at the same gateway before failing over.
    private static let transientCodes: Set<URLError.Code> = [
        .networkConnectionLost, .timedOut, .cannotConnectToHost,
        .cannotFindHost, .dnsLookupFailed, .badServerResponse,
    ]

    /// Fetch raw bytes for a CID, preferring the station that published it and
    /// falling back to public gateways.
    ///
    /// This is the path post media takes (`PostDecryptor`), which is where the
    /// biggest payloads in the app live. It used to be a single request to a
    /// single gateway with no retry and no fallback, so one dropped connection —
    /// the ordinary fate of a large transfer on mobile — reached the user as
    /// URLSession's raw "The network connection was lost." Retry and multi-gateway
    /// fallback fixed the small cases but not the real one, because every gateway
    /// ends at the same cold origin: a public gateway does not HAVE the user's
    /// content, it has to pull the blocks from the station over bitswap, and for a
    /// thinly-peered station that reproducibly gives up part-way through a large
    /// body.
    ///
    /// So the order now starts one step earlier. `publishedBy` names the station
    /// that published the cid; when that is a station this device is PAIRED to,
    /// the bytes are already pinned there and one authenticated hop fetches them
    /// with no DHT and no third party. Everything else is unchanged and still
    /// needed: content on stations the user only FOLLOWS has no station of ours to
    /// ask, and our own station can be asleep, moved, or off the network.
    ///
    /// Gateway ordering below is as it was: the configured gateway first (the
    /// user's choice, possibly a faster and more private LAN node), then public
    /// ones, with duplicates dropped so a user who configured ipfs.io does not get
    /// three attempts at the same host.
    func fetch(cid: String, publishedBy stationUid: String? = nil) async throws -> Data {
        if let stationUid, let station = stationContent {
            do {
                return try await station.fetchContent(cid: cid, fromStationUid: stationUid)
            } catch {
                // Every failure here means the same thing to us — ask a gateway.
                // Notably we do NOT try to re-resolve a stale endpoint: the
                // station's own IPNS recovery already runs on the authenticated
                // calls the feed makes anyway, and a second recovery path racing
                // it would just write the same field twice.
                print("[CipherFrame] station \(stationUid) could not serve \(cid) (\(error.localizedDescription)) — falling back to gateways")
            }
        }

        var gateways: [String] = []
        for g in [normalizedGatewayURL(), "https://dweb.link/ipfs/", "https://ipfs.io/ipfs/"]
        where !gateways.contains(g) {
            gateways.append(g)
        }

        var lastError: Error?

        for gateway in gateways {
            guard let url = URL(string: gateway + cid) else { continue }

            // Two attempts per gateway before failing over: re-asking a gateway
            // that already has the blocks is much cheaper than sending the next
            // one off to fetch them from the origin node.
            for attempt in 0..<2 {
                do {
                    var request = URLRequest(url: url)
                    request.timeoutInterval = 60
                    let (data, response) = try await session.data(for: request)

                    guard let http = response as? HTTPURLResponse,
                          (200...299).contains(http.statusCode) else {
                        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
                        lastError = APIError.ipfsError("HTTP \(status) from \(gateway)")
                        break // a status code won't change on retry — try the next gateway
                    }
                    return data
                } catch let error as URLError where error.code == .notConnectedToInternet {
                    // Genuinely offline. Trying two more gateways just makes the
                    // user wait longer to be told what they already suspect.
                    throw error
                } catch let error as URLError where Self.transientCodes.contains(error.code) {
                    lastError = error
                    if attempt == 0 {
                        try? await Task.sleep(nanoseconds: 400_000_000)
                        continue
                    }
                } catch {
                    lastError = error
                    break
                }
            }
        }

        throw lastError ?? APIError.ipfsError("Failed to fetch CID \(cid) from any gateway")
    }

    /// Fetch and decode JSON by CID. `publishedBy` has the same meaning as in
    /// `fetch(cid:publishedBy:)` — name the publishing station and it is asked first.
    func fetchJSON<T: Decodable>(cid: String, as type: T.Type, publishedBy stationUid: String? = nil) async throws -> T {
        let data = try await fetch(cid: cid, publishedBy: stationUid)
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw APIError.decodingError(error)
        }
    }

    /// Resolve an IPNS peer ID to get the published JSON (public.json).
    ///
    /// Strategy:
    /// 1. Try IPFS API nodes (/api/v0/name/resolve) — these actually participate in the DHT
    ///    and can resolve IPNS records reliably (same as `ipfs name resolve` CLI).
    /// 2. Fall back to public gateways (/ipns/) as a last resort.
    ///
    /// Public gateways often fail with 422 because they can't find the IPNS record
    /// for small/home IPFS nodes that aren't well-connected to the DHT.
    func resolveIPNS<T: Decodable>(peerId: String, as type: T.Type) async throws -> T {
        // Step 0: Delegated-routing — fetch + verify the SIGNED record (no IPFS
        // node, Ed25519-checked, not subject to gateway content-cache staleness),
        // then fetch the immutable /ipfs CID it points to.
        if let resolved = await IPNSRecordResolver.resolve(name: peerId, session: session) {
            if let data = try? await fetchFromAnyGateway(cid: resolved.cid),
               let result = try? JSONDecoder().decode(type, from: data) {
                print("[CipherFrame] IPNS resolved via delegated routing (verified, seq \(resolved.sequence))")
                return result
            }
        }

        // Step 1: Try resolving via IPFS API nodes (most reliable when configured)
        let apiNodes = ipfsAPINodes()
        var lastError: Error?

        for apiNode in apiNodes {
            do {
                let cid = try await resolveIPNSViaAPI(peerId: peerId, apiBase: apiNode)
                print("[CipherFrame] IPNS resolved to CID: \(cid) via API \(apiNode)")

                // Now fetch the actual content from the resolved CID
                let data = try await fetchFromAnyGateway(cid: cid)
                let result = try JSONDecoder().decode(type, from: data)
                print("[CipherFrame] IPNS content decoded successfully")
                return result
            } catch {
                print("[CipherFrame] IPFS API \(apiNode) failed: \(error.localizedDescription), trying next...")
                lastError = error
                continue
            }
        }

        // Step 2: Fall back to public gateways /ipns/ path (less reliable)
        let gateways = [
            "https://dweb.link/",
            "https://ipfs.io/",
        ]

        for gateway in gateways {
            let ipnsURL = gateway + "ipns/" + peerId
            guard let url = URL(string: ipnsURL) else { continue }

            print("[CipherFrame] IPNS gateway fallback: \(ipnsURL)")

            do {
                var request = URLRequest(url: url)
                request.timeoutInterval = 30
                let (data, response) = try await session.data(for: request)

                guard let httpResponse = response as? HTTPURLResponse,
                      (200...299).contains(httpResponse.statusCode) else {
                    let status = (response as? HTTPURLResponse)?.statusCode ?? -1
                    print("[CipherFrame] IPNS gateway returned HTTP \(status), trying next...")
                    lastError = APIError.ipfsError("HTTP \(status) from \(gateway)")
                    continue
                }

                let result = try JSONDecoder().decode(type, from: data)
                print("[CipherFrame] IPNS resolved successfully via gateway \(gateway)")
                return result
            } catch {
                print("[CipherFrame] IPNS gateway \(gateway) failed: \(error.localizedDescription), trying next...")
                lastError = error
                continue
            }
        }

        throw lastError ?? APIError.ipfsError("All IPNS resolution methods failed for \(peerId)")
    }

    // MARK: - IPFS API Node Resolution

    /// User-configurable IPFS API node for IPNS resolution.
    /// This should be the HTTP API (port 5001) of an IPFS node that can
    /// reach your station's DHT records — e.g., your Pi's LAN IP or your Mac.
    var ipfsAPINodeURL: String? {
        get { UserDefaults.standard.string(forKey: "ipfs_api_node_url") }
        set { UserDefaults.standard.set(newValue, forKey: "ipfs_api_node_url") }
    }

    /// Returns the list of IPFS API nodes to try for IPNS resolution.
    private func ipfsAPINodes() -> [String] {
        var nodes: [String] = []
        if let custom = ipfsAPINodeURL, !custom.isEmpty {
            nodes.append(custom)
        }
        return nodes
    }

    /// Resolves an IPNS name via the IPFS HTTP API (/api/v0/name/resolve).
    /// This is the same mechanism as `ipfs name resolve <peerId>` on the CLI.
    /// Returns the resolved CID path (e.g., "/ipfs/QmXxx...").
    private func resolveIPNSViaAPI(peerId: String, apiBase: String) async throws -> String {
        var base = apiBase
        if !base.hasSuffix("/") { base += "/" }
        let urlString = base + "api/v0/name/resolve?arg=" + peerId
        guard let url = URL(string: urlString) else {
            throw APIError.ipfsError("Invalid IPFS API URL: \(urlString)")
        }

        print("[CipherFrame] IPNS API resolve: \(urlString)")

        var request = URLRequest(url: url)
        request.httpMethod = "POST" // IPFS API requires POST
        request.timeoutInterval = 60 // IPNS resolution can be slow

        let (data, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw APIError.ipfsError("IPFS API resolve failed: HTTP \(status)")
        }

        // Response is JSON: {"Path": "/ipfs/QmXxx..."}
        struct NameResolveResponse: Decodable {
            let Path: String
        }

        let resolved = try JSONDecoder().decode(NameResolveResponse.self, from: data)
        // Extract CID from path like "/ipfs/QmXxx..."
        let cid = resolved.Path.replacingOccurrences(of: "/ipfs/", with: "")
        return cid
    }

    /// Fetches content by CID, trying multiple gateways.
    /// Kept as a name because the IPNS paths read better for it, but there is now
    /// exactly one implementation — `fetch(cid:)`. Two near-identical copies of
    /// this logic are what let the media path quietly miss out on the retry and
    /// fallback that resolution already had.
    private func fetchFromAnyGateway(cid: String) async throws -> Data {
        try await fetch(cid: cid)
    }

    /// Update the gateway URL and persist to UserDefaults
    func updateGateway(_ url: String) {
        gatewayBaseURL = url
        UserDefaults.standard.set(url, forKey: Constants.gatewayURLKey)
    }

    private func normalizedGatewayURL() -> String {
        var url = gatewayBaseURL
        if !url.hasSuffix("/") {
            url += "/"
        }
        return url
    }

    /// Returns the gateway base (scheme + host), e.g. "https://ipfs.io/"
    private func normalizedGatewayBase() -> String {
        var url = gatewayBaseURL
        // Strip /ipfs/ suffix to get base for building /ipns/ URLs
        if url.hasSuffix("/ipfs/") {
            url = String(url.dropLast(5)) // Remove "ipfs/"
        } else if url.hasSuffix("/ipfs") {
            url = String(url.dropLast(4)) // Remove "ipfs"
        }
        if !url.hasSuffix("/") {
            url += "/"
        }
        return url
    }
}
