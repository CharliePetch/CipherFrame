import Foundation
import Observation

@MainActor
@Observable
final class FeedViewModel {
    var items: [FeedItem] = []
    var isLoading = false
    var hasLoadedOnce = false
    var loadError: String?

    private let env: AppEnvironment
    private let aggregator: FeedAggregator

    init(env: AppEnvironment) {
        self.env = env
        self.aggregator = FeedAggregator(api: env.api, gateway: env.gateway, decryptor: env.decryptor)
    }

    func load() async {
        isLoading = true
        loadError = nil
        await env.refreshOwnProfile()
        items = await aggregator.buildFeed(ownProfile: env.myProfile)
        isLoading = false
        hasLoadedOnce = true
    }
}
