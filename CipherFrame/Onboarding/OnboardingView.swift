import SwiftUI

struct OnboardingView: View {
    @Bindable var viewModel: OnboardingViewModel

    /// Set when this flow is adding a station to an already-paired device
    /// (Settings → "Add another station"), where backing out has to be possible.
    /// Nil during first-run onboarding, which has nothing to go back to.
    var onCancel: (() -> Void)? = nil

    var body: some View {
        NavigationStack {
            stateContent
                .toolbar {
                    if let onCancel {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Cancel", action: onCancel)
                        }
                    }
                }
        }
    }

    @ViewBuilder
    private var stateContent: some View {
        switch viewModel.state {
        case .enterURL, .connecting:
            stationURLEntry
        case .enterPIN(_, let expiresAt):
            PairingView(viewModel: viewModel, expiresAt: expiresAt)
        case .verifying:
            verifyingView
        case .success:
            PairingSuccessView()
        case .error(let message):
            errorView(message: message)
        }
    }

    private var stationURLEntry: some View {
        VStack(spacing: 32) {
            Spacer()

            VStack(spacing: 12) {
                CipherMark(size: 64)
                    .foregroundStyle(CipherTheme.accent)

                Text("CipherFrame")
                    .font(.largeTitle.bold())

                Text("A self-hosted, post-quantum\nphoto & video network on Cipher Station")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Station URL")
                        .font(.headline)

                    TextField(
                        "", text: $viewModel.stationURL,
                        prompt: Text("https://my-station.example.com").foregroundStyle(CipherTheme.muted)
                    )
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .disabled(viewModel.state == .connecting)
                }

                Button(action: {
                    Task { await viewModel.connect() }
                }) {
                    Group {
                        if viewModel.state == .connecting {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Text("Connect")
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.stationURL.trimmingCharacters(in: .whitespaces).isEmpty || viewModel.state == .connecting)
            }
            .padding(.horizontal, 32)

            Spacer()
            Spacer()
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private var verifyingView: some View {
        VStack(spacing: 20) {
            ProgressView()
                .scaleEffect(1.5)
            Text("Verifying PIN...")
                .font(.headline)
                .foregroundStyle(.secondary)
        }
    }

    private func errorView(message: String) -> some View {
        VStack(spacing: 24) {
            Spacer()

            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 48))
                .foregroundStyle(.red)

            Text("Connection Failed")
                .font(.title2.bold())

            Text(message)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            Button("Try Again") {
                viewModel.reset()
            }
            .buttonStyle(.borderedProminent)

            Spacer()
        }
    }
}
