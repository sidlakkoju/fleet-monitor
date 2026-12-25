import AVFoundation
import SwiftUI
import UIKit

struct ScanView: View {
    @Environment(FleetModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var access = Access.unknown
    @State private var problem: String?

    private enum Access { case unknown, granted, denied, noCamera }

    var body: some View {
        Group {
            switch access {
            case .unknown: Color.clear
            case .granted:
                CameraPreview(isRunning: scenePhase == .active, onCode: read)
                    .ignoresSafeArea(edges: .bottom)
                    .accessibilityLabel("Camera view")
                    .overlay(alignment: .bottom) {
                        Text(problem ?? "Point the camera at the setup code.")
                            .font(.subheadline)
                            .foregroundStyle(problem == nil ? Theme.text : Theme.critical)
                            .multilineTextAlignment(.center)
                            .padding(12)
                            .background(Theme.background.opacity(0.85), in: .rect(cornerRadius: 12))
                            .padding(24)
                    }
            case .denied:
                ContentUnavailableView {
                    Label("Camera is off", systemImage: "camera")
                } description: {
                    Text("Allow the camera for Fleety in iOS Settings, or add the machine by hand.")
                } actions: {
                    Button("Open iOS Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            case .noCamera:
                ContentUnavailableView("No camera", systemImage: "camera", description: Text("Open the setup link on this device, or add the machine by hand."))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Scan setup code")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard AVCaptureDevice.default(for: .video) != nil else {
                access = .noCamera
                return
            }
            access = await AVCaptureDevice.requestAccess(for: .video) ? .granted : .denied
        }
    }

    private func read(_ code: String) {
        do {
            model.sheet = .link(try MachineLink(code))
        } catch {
            problem = error.text
        }
    }
}

private struct CameraPreview: UIViewRepresentable {
    var isRunning: Bool
    var onCode: @MainActor (String) -> Void

    func makeUIView(context: Context) -> CameraView {
        let view = CameraView()
        view.onCode = onCode
        return view
    }

    func updateUIView(_ view: CameraView, context: Context) {
        view.onCode = onCode
        view.setRunning(isRunning)
    }

    static func dismantleUIView(_ view: CameraView, coordinator: ()) {
        view.setRunning(false)
    }
}

private final class CameraView: UIView, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: (@MainActor (String) -> Void)?
    private let camera = Camera()
    private var lastCode: String?

    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    override init(frame: CGRect) {
        super.init(frame: frame)
        guard let preview = layer as? AVCaptureVideoPreviewLayer else { return }
        preview.videoGravity = .resizeAspectFill
        preview.session = camera.session
        camera.configure(delegate: self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func setRunning(_ running: Bool) { camera.setRunning(running) }

    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let code = objects.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first else { return }
        MainActor.assumeIsolated {
            guard code != lastCode else { return }
            lastCode = code
            onCode?(code)
        }
    }
}

private final class Camera: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "camera")

    func configure(delegate: any AVCaptureMetadataOutputObjectsDelegate) {
        guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(delegate, queue: .main)
        if output.availableMetadataObjectTypes.contains(.qr) { output.metadataObjectTypes = [.qr] }
    }

    func setRunning(_ running: Bool) {
        queue.async { [self] in
            if running, !session.isRunning { session.startRunning() }
            if !running, session.isRunning { session.stopRunning() }
        }
    }
}
