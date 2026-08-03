import SwiftUI

struct PairingView: View {
    @Bindable var viewModel: OnboardingViewModel
    let expiresAt: Date

    @State private var remainingSeconds: Int = 0
    @State private var timer: Timer?
    @FocusState private var isPINFieldFocused: Bool

    var body: some View {
        VStack(spacing: 32) {
            Spacer()

            VStack(spacing: 12) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 48))
                    .foregroundStyle(CipherTheme.accent)

                Text("Enter Pairing PIN")
                    .font(.title2.bold())

                Text("Check your station's logs for the\n6-digit pairing code")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            // PIN entry
            VStack(spacing: 16) {
                // Visual digit boxes — tapping anywhere focuses the real field
                ZStack {
                    // The actual text field (invisible but focusable)
                    TextField("", text: $viewModel.pin)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .focused($isPINFieldFocused)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .opacity(0)
                        .onChange(of: viewModel.pin) { _, newValue in
                            let filtered = String(newValue.filter { $0.isNumber }.prefix(6))
                            if filtered != newValue {
                                viewModel.pin = filtered
                            }
                        }

                    // Digit boxes drawn on top
                    HStack(spacing: 12) {
                        ForEach(0..<6, id: \.self) { index in
                            pinDigitBox(at: index)
                        }
                    }
                    .allowsHitTesting(false) // Let taps pass through to the TextField
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    isPINFieldFocused = true
                }

                // Countdown
                if remainingSeconds > 0 {
                    Text("Expires in \(remainingSeconds)s")
                        .font(.caption)
                        .foregroundStyle(remainingSeconds < 30 ? .red : .secondary)
                } else {
                    Text("PIN expired")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            .padding(.horizontal, 32)

            Button(action: {
                Task { await viewModel.confirmPIN() }
            }) {
                Text("Verify")
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
            }
            .buttonStyle(.borderedProminent)
            .disabled(viewModel.pin.count != 6 || remainingSeconds <= 0)
            .padding(.horizontal, 32)

            Button("Cancel") {
                viewModel.reset()
            }
            .foregroundStyle(.secondary)

            Spacer()
            Spacer()
        }
        .onAppear {
            startTimer()
            // Auto-focus the PIN field after a short delay
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                isPINFieldFocused = true
            }
        }
        .onDisappear { timer?.invalidate() }
    }

    private func pinDigitBox(at index: Int) -> some View {
        let digits = Array(viewModel.pin)
        let char = index < digits.count ? String(digits[index]) : ""
        let isCurrent = index == viewModel.pin.count
        let isFilled = index < viewModel.pin.count

        return Text(char)
            .font(.title.monospaced())
            .frame(width: 44, height: 56)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(
                        isFilled ? CipherTheme.accent :
                        isCurrent && isPINFieldFocused ? CipherTheme.accent.opacity(0.6) :
                        Color.gray.opacity(0.3),
                        lineWidth: isCurrent && isPINFieldFocused ? 2.5 : 2
                    )
            )
            .animation(.easeInOut(duration: 0.15), value: viewModel.pin)
    }

    private func startTimer() {
        updateRemaining()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            updateRemaining()
        }
    }

    private func updateRemaining() {
        let remaining = Int(expiresAt.timeIntervalSinceNow)
        remainingSeconds = max(0, remaining)
        if remainingSeconds <= 0 {
            timer?.invalidate()
        }
    }
}
