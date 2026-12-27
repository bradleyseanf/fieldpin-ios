import SwiftUI
import AVFoundation

struct CameraPage: View {
    @ObservedObject var camera: CameraModel
    @ObservedObject var link: WatchLink
    @Environment(\.scenePhase) private var scene
    @State private var showOptions = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 0) {
            PageTop(title: "Camera") {
                Button { showOptions = true } label: {
                    Image(systemName: "slider.horizontal.3").font(.title3.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Camera options")
                .disabled(camera.phase != .off)
            }
            IntroPanel(artwork: "ShutterBody", title: "Remote shutter",
                       subtitle: "Open the camera here, then use Stillcue on your watch. Keep this screen open.") {
                Button(camera.phase == .opening ? "Opening camera" : "Open camera") { camera.open() }
                    .disabled(camera.phase != .off)
                    .buttonStyle(StrongAction())
                    .accessibilityIdentifier("camera.open")
            }
        }
        .background(Color.paper.ignoresSafeArea())
        .onChange(of: scene) { _, value in
            if value == .background || (value == .inactive && camera.showing) { camera.close() }
        }
        .sheet(isPresented: $showOptions) {
            NavigationStack {
                Form {
                    Section {
                        Toggle("Watch preview", isOn: $camera.preview)
                    } footer: { Text("Send occasional low-resolution grayscale frames to your chosen watch.") }
                    Section {
                        Toggle("Video sound", isOn: $camera.microphone)
                    } footer: { Text("Include microphone audio when recording video.") }
                }
                .navigationTitle("Camera options").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { showOptions = false } }
            }.tint(.pine).presentationDetents([.medium, .large])
        }
        .fullScreenCover(isPresented: Binding(get: { camera.showing }, set: { if !$0 { camera.close() } })) {
            CameraControls(camera: camera, link: link)
        }
        .alert("Camera unavailable", isPresented: Binding(get: { camera.problem != nil }, set: { if !$0 { camera.problem = nil } })) {
            if camera.settingsNeeded {
                Button("Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
            }
            Button("OK", role: .cancel) { camera.problem = nil }
        } message: { Text(camera.problem ?? "") }
    }
}

private final class LensLayer: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
}

private struct Viewfinder: UIViewRepresentable {
    let session: AVCaptureSession
    let front: Bool
    func makeUIView(context: Context) -> LensLayer {
        let view = LensLayer()
        view.preview.videoGravity = .resizeAspect
        view.preview.session = session
        return view
    }
    func updateUIView(_ view: LensLayer, context: Context) {
        guard let connection = view.preview.connection else { return }
        if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = front
        }
    }
    static func dismantleUIView(_ view: LensLayer, coordinator: ()) { view.preview.session = nil }
}

private struct CameraControls: View {
    @ObservedObject var camera: CameraModel
    @ObservedObject var link: WatchLink
    @State private var video = false
    private var recording: Bool { camera.phase == .video }
    private var activeVideo: Bool { recording || video }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button { camera.close() } label: {
                    Image(systemName: "xmark").frame(width: 48, height: 48)
                }.accessibilityLabel("Close camera")
                Spacer()
                if let since = camera.videoBegan {
                    Text(since, style: .timer).monospacedDigit().foregroundStyle(Color.photo)
                } else {
                    Text(camera.notice ?? (link.connected ? "Watch connected" : "iPhone only"))
                        .font(.subheadline.weight(.medium))
                }
                Spacer()
                Button { camera.perform("flip") } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.camera").frame(width: 48, height: 48)
                }.accessibilityLabel("Switch camera").disabled(camera.phase != .ready)
            }.font(.title3)
            Viewfinder(session: camera.engine.session, front: camera.front)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel(camera.front ? "Front camera" : "Back camera")
            HStack(spacing: 16) {
                ForEach(1...3, id: \.self) { factor in
                    Button("\(factor)×") { camera.perform("zoom", zoom: factor) }
                        .frame(width: 48, height: 48)
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(camera.zoom == factor ? .black : .white)
                        .background(camera.zoom == factor ? Color.photo : Color.white.opacity(0.14), in: Circle())
                        .accessibilityAddTraits(camera.zoom == factor ? .isSelected : [])
                }
            }.disabled(camera.phase != .ready)
            if camera.movie {
                HStack(spacing: 26) {
                    Button("Photo") { video = false }.foregroundStyle(activeVideo ? Color.white : Color.photo)
                    Button("Video") { video = true }.foregroundStyle(activeVideo ? Color.photo : Color.white)
                }
                .frame(minHeight: 44).font(.headline).disabled(camera.phase != .ready)
            }
            Button {
                camera.perform(recording ? "stop" : activeVideo ? "start" : "photo")
            } label: {
                ZStack {
                    Circle().stroke(.white, lineWidth: 4).frame(width: 82, height: 82)
                    if recording {
                        RoundedRectangle(cornerRadius: 9).fill(Color.photo).frame(width: 36, height: 36)
                    } else if camera.phase == .busy {
                        ProgressView().tint(.white)
                    } else {
                        Circle().fill(activeVideo ? Color.photo : Color.white).frame(width: 67, height: 67)
                    }
                }.contentShape(Circle())
            }
            .accessibilityLabel(recording ? "Stop recording" : activeVideo ? "Start recording" : "Take photo")
            .disabled(camera.phase == .busy)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white).tint(.white).preferredColorScheme(.dark)
        .interactiveDismissDisabled()
    }
}
