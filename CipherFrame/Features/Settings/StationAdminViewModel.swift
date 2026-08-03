import Foundation
import Observation

/// Owner-only follower management: list pending follow requests and approve /
/// reject / revoke them. Approving triggers the station to seal post envelopes
/// to the new follower.
@MainActor
@Observable
final class StationAdminViewModel {
    var pending: [PendingFollowerEntry] = []
    var approvedFollowers: [CipherFollower] = []
    var isLoading = false
    var busyId: String?
    var error: String?

    private let env: AppEnvironment
    init(env: AppEnvironment) { self.env = env }

    func load() async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            pending = try await env.api.fetchPendingFollowers().pending.filter { ($0.allowed ?? "") != "Allowed" }
            approvedFollowers = try await env.api.fetchFollowers().followers
        } catch {
            self.error = error.localizedDescription
        }
    }

    func approve(_ entry: PendingFollowerEntry) async {
        busyId = entry.id
        defer { busyId = nil }
        do {
            _ = try await env.api.approveFollower(uid: entry.uid, deviceUid: entry.deviceUid)
            await load()
        } catch { self.error = error.localizedDescription }
    }

    func reject(_ entry: PendingFollowerEntry) async {
        busyId = entry.id
        defer { busyId = nil }
        do {
            _ = try await env.api.removeFollower(uid: entry.uid, deviceUid: entry.deviceUid)
            await load()
        } catch { self.error = error.localizedDescription }
    }

    func revoke(_ follower: CipherFollower) async {
        busyId = follower.uid
        defer { busyId = nil }
        do {
            _ = try await env.api.removeFollower(uid: follower.uid, deviceUid: nil)
            await load()
        } catch { self.error = error.localizedDescription }
    }
}
