import SwiftUI

/// Boot state machine: onboarding (unpaired) → locked (biometric) → main app.
struct RootView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var onboardingVM: OnboardingViewModel?

    var body: some View {
        Group {
            if !env.isPaired {
                OnboardingView(viewModel: onboardingViewModel)
                    .onChange(of: onboardingViewModel.state) { _, state in
                        if state == .success {
                            // Pairing persisted credentials; drop into the app.
                            Task {
                                await env.refreshOwnProfile()
                                onboardingVM = nil
                            }
                        }
                    }
            } else if env.isLocked {
                LockScreenView()
            } else {
                MainTabView()
                    // Identity, not decoration: switching stations changes
                    // `sessionId`, which tears the whole tab tree down and
                    // rebuilds it. Every feed / profile / settings view model
                    // hangs off `@State` inside it, so this is what stops
                    // station A's posts from being shown under B's identity.
                    .id(env.sessionId)
                    .task { await env.refreshOwnProfile() }
            }
        }
    }

    private var onboardingViewModel: OnboardingViewModel {
        if let vm = onboardingVM { return vm }
        let vm = env.makeOnboardingViewModel()
        DispatchQueue.main.async { onboardingVM = vm }
        return vm
    }
}
