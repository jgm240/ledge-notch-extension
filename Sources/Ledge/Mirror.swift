import SwiftUI
import AVFoundation

/// The camera runs only while this view is on screen.
final class CameraModel: ObservableObject {
    let session = AVCaptureSession()
    @Published var denied = false
    private let queue = DispatchQueue(label: "ledge.camera")

    func start() {
        AVCaptureDevice.requestAccess(for: .video) { [self] granted in
            DispatchQueue.main.async { self.denied = !granted }
            guard granted else { return }
            queue.async { [self] in
                if session.inputs.isEmpty,
                   let device = AVCaptureDevice.default(for: .video),
                   let input = try? AVCaptureDeviceInput(device: device),
                   session.canAddInput(input) {
                    session.addInput(input)
                }
                session.startRunning()
            }
        }
    }

    func stop() {
        queue.async { [session] in session.stopRunning() }
    }
}

private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

struct MirrorView: View {
    @StateObject private var camera = CameraModel()
    @Environment(\.cornerScale) private var cornerScale

    var body: some View {
        Group {
            if camera.denied {
                Text("Allow camera access in System Settings → Privacy & Security")
                    .font(Theme.font(12)).foregroundStyle(Theme.secondary)
            } else {
                CameraPreview(session: camera.session)
                    .scaleEffect(x: -1, y: 1)
                    .frame(width: 240)
                    .clipShape(Rounded(radius: 24, scale: cornerScale))
                    .overlay(Rounded(radius: 24, scale: cornerScale)
                        .strokeBorder(LinearGradient(colors: [Theme.violet, Theme.pink], startPoint: .topLeading,
                                                     endPoint: .bottomTrailing), lineWidth: 1.5))
            }
        }
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
    }
}
