import SwiftUI

struct LockScreenView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var authenticating = false

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            CipherMark(size: 56)
                .foregroundStyle(CipherTheme.accent)
            Text("CipherFrame is locked")
                .font(.title3.bold())
            Button {
                Task { await authenticate() }
            } label: {
                Label("Unlock with \(BiometricAuthService.biometricName)",
                      systemImage: BiometricAuthService.biometricIcon)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
            }
            .buttonStyle(.borderedProminent)
            .padding(.horizontal, 40)
            .disabled(authenticating)
            Spacer()
        }
        .task { await authenticate() }
    }

    private func authenticate() async {
        guard !authenticating else { return }
        authenticating = true
        defer { authenticating = false }
        if await BiometricAuthService.authenticate() {
            env.unlock()
        }
    }
}
