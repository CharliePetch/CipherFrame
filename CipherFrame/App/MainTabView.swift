import SwiftUI

/// Instagram-style 5-item bottom bar. The center "+" opens the composer modally
/// rather than acting as a real tab.
struct MainTabView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var selectedTab = 0
    @State private var showComposer = false

    var body: some View {
        TabView(selection: $selectedTab) {
            FeedView()
                .tabItem { Image(systemName: selectedTab == 0 ? "house.fill" : "house") }
                .tag(0)

            ExploreView()
                .tabItem { Image(systemName: "magnifyingglass") }
                .tag(1)

            // Center compose slot — selecting it pops the composer and bounces back.
            Color.clear
                .tabItem { Image(systemName: "plus.app") }
                .tag(2)

            ActivityView()
                .tabItem { Image(systemName: selectedTab == 3 ? "heart.fill" : "heart") }
                .tag(3)

            // Wrapped here rather than inside ProfileView, because ProfileView is
            // also pushed as a destination from Feed and Explore, which already
            // supply a stack — owning one would nest them. As a tab root it had
            // none at all, so its .toolbar had no navigation bar to render into
            // and the settings gear was simply invisible on this tab (and
            // .navigationDestination never fired).
            NavigationStack { ProfileView(targetUid: nil) }
                .tabItem { Image(systemName: selectedTab == 4 ? "person.circle.fill" : "person.circle") }
                .tag(4)
        }
        .onChange(of: selectedTab) { old, new in
            if new == 2 {
                showComposer = true
                selectedTab = old   // stay on the previous tab behind the sheet
            }
        }
        .fullScreenCover(isPresented: $showComposer) {
            ComposerFlowView { posted in
                showComposer = false
                if posted { selectedTab = 4 } // jump to profile after posting
            }
        }
    }
}
