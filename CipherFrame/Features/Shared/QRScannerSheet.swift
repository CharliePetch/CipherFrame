import AVFoundation
import SwiftUI
import UIKit

/// Camera QR scanner, presented as a sheet. Hands the decoded string back and
/// dismisses; deciding what the string means is the caller's job.
///
/// Every way this can fail to show a camera has its own message. A scanner that
/// presents a black rectangle and never reacts is indistinguishable from a
/// broken app, and the first place this gets opened is the simulator, which has
/// no camera at all.
struct QRScannerSheet: View {
    let onScan: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var state: CameraState = .checking

    private enum CameraState {
        case checking
        case ready
        case denied
        case unavailable
    }

    var body: some View {
        NavigationStack {
            Group {
                switch state {
                case .checking:
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .ready:
                    scanner
                case .denied:
                    message(
                        icon: "lock.slash",
                        title: "Camera access is off",
                        body: "CipherFrame needs the camera to read a QR code. Turn it on in Settings, or close this and paste the station link instead.",
                        action: ("Open Settings", openSystemSettings)
                    )
                case .unavailable:
                    message(
                        icon: "camera.badge.ellipsis",
                        title: "No camera on this device",
                        body: "There's no camera to scan with — the Simulator never has one. Close this and paste the station link instead.",
                        action: nil
                    )
                }
            }
            .navigationTitle("Scan QR Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task { await prepare() }
        }
    }

    private var scanner: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            QRScannerView { value in
                onScan(value)
                dismiss()
            }
            .ignoresSafeArea()

            VStack {
                Spacer()
                RoundedRectangle(cornerRadius: 12)
                    .stroke(CipherTheme.accent, lineWidth: 1)
                    .frame(width: 240, height: 240)
                Spacer()
                Text("Point at a station's QR code")
                    .font(.footnote)
                    .foregroundStyle(.white)
                    .padding(.bottom, 40)
            }
        }
    }

    private func message(
        icon: String,
        title: String,
        body: String,
        action: (title: String, run: () -> Void)?
    ) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 40))
                .foregroundStyle(.secondary)

            Text(title)
                .font(.headline)

            Text(body)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            if let action {
                Button(action.title, action: action.run)
                    .buttonStyle(.bordered)
                    .padding(.top, 4)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Availability is checked before authorization on purpose: asking for camera
    /// permission on a device with no camera prompts the user for nothing.
    private func prepare() async {
        guard AVCaptureDevice.default(for: .video) != nil else {
            state = .unavailable
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            state = .ready
        case .notDetermined:
            state = await AVCaptureDevice.requestAccess(for: .video) ? .ready : .denied
        default:
            state = .denied   // .denied, or .restricted by a device policy
        }
    }

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

// MARK: - Capture session

struct QRScannerView: UIViewControllerRepresentable {
    let onScan: (String) -> Void

    func makeUIViewController(context: Context) -> QRScannerViewController {
        let controller = QRScannerViewController()
        controller.onScan = onScan
        return controller
    }

    func updateUIViewController(_ uiViewController: QRScannerViewController, context: Context) {
        uiViewController.onScan = onScan
    }
}

final class QRScannerViewController: UIViewController {
    var onScan: ((String) -> Void)?

    private let session = AVCaptureSession()
    /// `startRunning()` blocks until the session is up, so it never runs on main.
    private let sessionQueue = DispatchQueue(label: "com.cipherframe.qrscanner")
    private lazy var previewLayer = AVCaptureVideoPreviewLayer(session: session)
    private var hasScanned = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        previewLayer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(previewLayer)
        configureSession()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer.frame = view.bounds

        // Cosmetic only — code detection is orientation-independent, but a
        // sideways preview in landscape reads as a bug.
        if let connection = previewLayer.connection,
           let orientation = view.window?.windowScene?.interfaceOrientation {
            let angle: CGFloat
            switch orientation {
            case .portraitUpsideDown: angle = 270
            case .landscapeLeft: angle = 180
            case .landscapeRight: angle = 0
            default: angle = 90
            }
            if connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        sessionQueue.async { [session] in
            if !session.isRunning { session.startRunning() }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        sessionQueue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    private func configureSession() {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else { return }

        session.beginConfiguration()
        defer { session.commitConfiguration() }

        guard session.canAddInput(input) else { return }
        session.addInput(input)

        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        // Set only after the output joins the session: until then it advertises
        // no available types and assigning .qr traps.
        output.metadataObjectTypes = [.qr]
    }
}

extension QRScannerViewController: AVCaptureMetadataOutputObjectsDelegate {
    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !hasScanned,
              let code = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let value = code.stringValue else { return }

        // A code sitting in frame keeps firing this callback; latch so one scan
        // can't kick off the follow flow several times over.
        hasScanned = true
        sessionQueue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        onScan?(value)
    }
}
