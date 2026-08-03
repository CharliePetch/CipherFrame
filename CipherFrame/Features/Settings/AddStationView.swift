import SwiftUI

/// Pairs an ADDITIONAL station from inside the app.
///
/// Deliberately the same `OnboardingViewModel` the first-run flow uses: pairing
/// already mints a fresh ML-KEM/ML-DSA keypair on every run, so a second station
/// gets its own device identity for free. The only difference is where the
/// result lands — `CredentialStore.store` adds to the set instead of replacing
/// it, and makes the newly paired station active.
struct AddStationView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var viewModel: OnboardingViewModel?
    @State private var didFinish = false

    var body: some View {
        Group {
            if let viewModel {
                OnboardingView(viewModel: viewModel, onCancel: { dismiss() })
                    .onChange(of: viewModel.state) { _, state in
                        guard state == .success, !didFinish else { return }
                        didFinish = true
                        let env = self.env
                        // Captured now: the store has the station but has not made
                        // it active, so `credentials` still names the previous one.
                        guard let newStationUid = viewModel.pairedStationUid else { return }
                        Task { @MainActor in
                            // Show the success screen, close this flow, and only
                            // then swap identity: `didAddStation` rebuilds the
                            // whole tab tree, which is the view presenting us.
                            try? await Task.sleep(for: .seconds(1.2))
                            dismiss()
                            try? await Task.sleep(for: .seconds(0.4))
                            env.didAddStation(newStationUid)
                            await env.refreshOwnProfile()
                        }
                    }
            } else {
                ProgressView()
            }
        }
        .task { if viewModel == nil { viewModel = env.makeOnboardingViewModel() } }
    }
}
