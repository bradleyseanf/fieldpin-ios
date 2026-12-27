import SwiftUI
import AVFoundation

struct CameraPage: View {
    @ObservedObject var camera: CameraModel
    @ObservedObject var link: WatchLink
    @Binding var tab: AppTab
    @Environment(\.scenePhase) private var scene
    @State private var showOptions = false
    @Environment(\.openURL) private var openURL

    private var introduction: String {
        if link.connected { return "Open Stillcue on your watch. Tap the white shutter to take a photo." }
        if link.model == nil { return "Pair your watch with Fieldpin to take a photo from your wrist." }
        return link.connectionHint
    }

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
            IntroPanel(artwork: "ShutterBody", title: "Remote shutter", subtitle: introduction) {
                if link.model == nil {
                    Button("Set up watch") { tab = .watch }.buttonStyle(StrongAction())
                        .accessibilityIdentifier("camera.pair")
                } else if !link.connected {
                    if link.bluetoothBlocked {
                        Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                            .buttonStyle(StrongAction())
                    } else {
                        Button("Reconnect watch") { link.reconnect() }.buttonStyle(StrongAction())
                    }
                }
                if link.connected {
                    Toggle("Live view", isOn: $camera.preview)
                        .font(.headline).frame(minHeight: 44)
                        .disabled(camera.phase != .off)
                        .accessibilityHint("Show the camera in color on your watch.")
                    Button(camera.phase == .opening ? "Opening camera" : "Open camera") { camera.open(watch: link.identity) }
                        .disabled(camera.phase != .off)
                        .buttonStyle(StrongAction()).accessibilityIdentifier("camera.open")
                } else {
                    Button("Use iPhone only") { camera.open() }
                        .font(.headline).frame(minHeight: 44)
                        .disabled(camera.phase != .off).accessibilityIdentifier("camera.open")
                }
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
                        Toggle("Live view", isOn: $camera.preview)
                    } footer: { Text("The color viewfinder updates over Bluetooth. Speed depends on the connection.") }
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

private struct CameraGlass: ViewModifier {
    let capsule: Bool
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if capsule { content.glassEffect(.regular.tint(.black.opacity(0.34)), in: Capsule()) }
            else { content.glassEffect(.regular.tint(.black.opacity(0.34)).interactive(), in: Circle()) }
        } else if capsule {
            content.background(.ultraThinMaterial, in: Capsule())
        } else {
            content.background(.ultraThinMaterial, in: Circle())
        }
    }
}

private struct CameraControls: View {
    @ObservedObject var camera: CameraModel
    @ObservedObject var link: WatchLink
    @State private var video = false
    @State private var launched = false
    @State private var fit = false
    private var recording: Bool { camera.phase == .video }
    private var activeVideo: Bool { recording || video }

    private var status: some View {
        Group {
            if let since = camera.videoBegan {
                HStack(spacing: 8) {
                    Circle().fill(Color.photo).frame(width: 9, height: 9).accessibilityHidden(true)
                    Text(since, style: .timer).monospacedDigit().foregroundStyle(.white)
                }
            } else if let notice = camera.notice {
                Text(notice).accessibilityAddTraits(.updatesFrequently)
            } else if !camera.usingWatch {
                Text("iPhone only")
            } else if link.connected && link.stillcueLive {
                Label("Stillcue connected", systemImage: "checkmark.circle.fill")
            } else if link.connected {
                Button { link.openStillcue() } label: {
                    Label(link.cameraHint ?? "Open Stillcue", systemImage: "applewatch")
                        .frame(minHeight: 44)
                }
                .accessibilityHint("Asks your Garmin to open Stillcue")
            } else {
                Text(link.model == nil ? "iPhone only" : "Watch offline")
            }
        }.font(.subheadline.weight(.medium)).lineLimit(2).minimumScaleFactor(0.80)
            .padding(.horizontal, 15).frame(minHeight: 44)
            .background(.black.opacity(recording ? 0.55 : 0.16), in: Capsule())
            .modifier(CameraGlass(capsule: true))
    }

    private var shutter: some View {
        Button {
            camera.perform(recording ? "stop" : activeVideo ? "start" : "photo")
        } label: {
            ZStack {
                Circle().stroke(.white, lineWidth: 4).frame(width: 78, height: 78)
                if recording {
                    RoundedRectangle(cornerRadius: 9).fill(Color.photo).frame(width: 34, height: 34)
                } else if camera.phase == .busy {
                    ProgressView().tint(.white)
                } else {
                    Circle().fill(activeVideo ? Color.photo : Color.white).frame(width: 66, height: 66)
                }
            }.contentShape(Circle()).shadow(color: .black.opacity(0.32), radius: 3, y: 1)
        }
        .accessibilityLabel(recording ? "Stop recording" : activeVideo ? "Start recording" : "Take photo")
        .disabled(camera.phase == .busy)
    }

    private var modePicker: some View {
        HStack(spacing: 0) {
            ForEach([false, true], id: \.self) { isVideo in
                Button { video = isVideo } label: {
                    Text(isVideo ? "Video" : "Photo").font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        .foregroundStyle(activeVideo == isVideo ? Color.night : .white)
                        .background(activeVideo == isVideo ? Color.white : Color.clear, in: Capsule())
                }.accessibilityAddTraits(activeVideo == isVideo ? .isSelected : [])
            }
        }.padding(3).modifier(CameraGlass(capsule: true)).disabled(camera.phase != .ready)
    }

    private func openRemoteIfNeeded() {
        guard camera.usingWatch, link.connected, !launched else { return }
        launched = true
        link.openStillcue()
    }

    var body: some View {
        ZStack {
            Viewfinder(camera: camera, fit: fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
                .accessibilityLabel(camera.front ? "Front camera" : "Back camera")
            LinearGradient(stops: [
                .init(color: .black.opacity(0.38), location: 0),
                .init(color: .clear, location: 0.23),
                .init(color: .clear, location: 0.57),
                .init(color: .black.opacity(0.52), location: 1)
            ], startPoint: .top, endPoint: .bottom).ignoresSafeArea().allowsHitTesting(false)
            VStack(spacing: 16) {
                HStack {
                    Button { camera.close() } label: {
                        Image(systemName: "xmark").frame(width: 48, height: 48)
                    }
                    .modifier(CameraGlass(capsule: false)).accessibilityLabel("Close camera")
                    Spacer(minLength: 0)
                    status
                    Spacer(minLength: 0)
                    Button { fit.toggle() } label: {
                        Image(systemName: fit ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                            .frame(width: 48, height: 48)
                    }
                    .modifier(CameraGlass(capsule: false))
                    .accessibilityLabel(fit ? "Fill screen" : "Show full frame")
                }
                Spacer(minLength: 10)
                ZoomDial(camera: camera)
                ZStack {
                    shutter
                    HStack {
                        Spacer()
                        Button { camera.perform("flip") } label: {
                            Image(systemName: "arrow.triangle.2.circlepath.camera")
                                .font(.title2.weight(.medium)).frame(width: 54, height: 54)
                        }.modifier(CameraGlass(capsule: false))
                            .accessibilityLabel("Switch camera").disabled(camera.phase != .ready)
                    }.padding(.horizontal, 14)
                }
                if camera.movie { modePicker }
            }.padding(.horizontal, 16).padding(.vertical, 12)
        }
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white).tint(.white).preferredColorScheme(.dark)
        .buttonStyle(.plain)
        .onAppear { openRemoteIfNeeded() }
        .onChange(of: camera.front) { _, selfie in fit = selfie }
        .onChange(of: link.connected) { _, ready in
            if ready { openRemoteIfNeeded() }
            else { launched = false }
        }
        .interactiveDismissDisabled()
    }
}
