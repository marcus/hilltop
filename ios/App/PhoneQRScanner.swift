@preconcurrency import AVFoundation
import SwiftUI
import UIKit

/// Native camera QR code scanner with graceful permission and simulator fallback.
struct PhoneQRScanner: View {
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    let onScan: (String) -> Void

    private enum Status: Equatable {
        case checking
        case unavailable
        case denied
        case ready
    }

    @State private var status: Status = .checking

    var body: some View {
        Group {
            switch status {
            case .checking:
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 220)
            case .ready:
                QRCameraPreview(onScan: onScan)
                    .frame(maxWidth: .infinity, minHeight: 240, maxHeight: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color(theme.outline).opacity(0.4), lineWidth: 1)
                    }
                    .accessibilityLabel("Camera preview scanning for a QR code")
            case .unavailable:
                VStack(spacing: 12) {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.screenTitle)
                        .foregroundStyle(Color(theme.secondary))
                    Text("Camera isn’t available on this device. Paste your pairing link below.")
                        .font(.secondaryText)
                        .foregroundStyle(Color(theme.secondary))
                        .multilineTextAlignment(.center)
                }
                .padding(20)
                .frame(maxWidth: .infinity, minHeight: 160)
                .background(Color(theme.control), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            case .denied:
                VStack(spacing: 12) {
                    Image(systemName: "camera.fill")
                        .font(.screenTitle)
                        .foregroundStyle(Color(theme.secondary))
                    Text("Allow camera access to scan a QR code, or paste your pairing link below.")
                        .font(.secondaryText)
                        .foregroundStyle(Color(theme.secondary))
                        .multilineTextAlignment(.center)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .font(.button)
                    .frame(minHeight: 44)
                }
                .padding(20)
                .frame(maxWidth: .infinity, minHeight: 160)
                .background(Color(theme.control), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .task { await checkPermission() }
        .onChange(of: scenePhase) { _, now in
            if now == .active {
                Task { await checkPermission() }
            }
        }
    }

    private func checkPermission() async {
        guard AVCaptureDevice.default(for: .video) != nil else {
            status = .unavailable
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            status = .ready
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            status = granted ? .ready : .denied
        case .denied, .restricted:
            status = .denied
        @unknown default:
            status = .unavailable
        }
    }
}

private struct QRCameraPreview: UIViewRepresentable {
    let onScan: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onScan: onScan) }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        context.coordinator.configure(preview: view)
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        context.coordinator.onScan = onScan
    }

    static func dismantleUIView(_ uiView: PreviewView, coordinator: Coordinator) {
        uiView.previewLayer.session = nil
        coordinator.stop()
    }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable {
        var onScan: (String) -> Void
        private let session = AVCaptureSession()
        private let queue = DispatchQueue(label: "com.opentangle.hilltop.qr")
        private var finished = false

        init(onScan: @escaping (String) -> Void) {
            self.onScan = onScan
        }

        @MainActor func configure(preview: PreviewView) {
            preview.previewLayer.session = session
            preview.previewLayer.videoGravity = .resizeAspectFill
            let captureSession = session
            queue.async { [weak self] in
                guard let self else { return }
                guard let device = AVCaptureDevice.default(for: .video),
                      let input = try? AVCaptureDeviceInput(device: device),
                      captureSession.canAddInput(input) else { return }
                captureSession.beginConfiguration()
                captureSession.addInput(input)
                let output = AVCaptureMetadataOutput()
                if captureSession.canAddOutput(output) {
                    captureSession.addOutput(output)
                    output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
                    output.metadataObjectTypes = [.qr]
                }
                captureSession.commitConfiguration()
                captureSession.startRunning()
            }
        }

        func stop() {
            let session = self.session
            queue.async {
                guard session.isRunning else { return }
                session.stopRunning()
            }
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard !finished,
                  let obj = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
                  obj.type == .qr,
                  let value = obj.stringValue,
                  PairingLink.extract(from: value) != nil || ChatStore.link(in: value) != nil else { return }
            finished = true
            stop()
            onScan(value)
        }
    }
}
