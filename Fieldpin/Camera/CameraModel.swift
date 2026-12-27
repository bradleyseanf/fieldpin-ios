import SwiftUI
import AVFoundation
import Photos
import FieldpinKit

@MainActor
final class CameraModel: ObservableObject {
    enum Phase { case off, opening, ready, busy, video }

    let engine = CaptureEngine()
    @Published private(set) var phase: Phase = .off
    @Published private(set) var front = false
    @Published private(set) var zoom = 1
    @Published private(set) var movie = false
    @Published private(set) var videoBegan: Date?
    @Published private(set) var notice: String?
    @Published var preview = false
    @Published var microphone = false
    @Published var problem: String?
    @Published var settingsNeeded = false

    private var gate = SessionGate()
    private var opening: Task<Void, Never>?
    private var id: UUID?
    private var image: (Date, String)?
    private var receipt: (Date, String)?
    private var showNotice: Task<Void, Never>?

    var showing: Bool { phase == .ready || phase == .busy || phase == .video }

    func open() {
        guard phase == .off else { return }
        problem = nil
        settingsNeeded = false
        #if targetEnvironment(simulator)
        problem = "Use a physical iPhone to take photos and videos."
        return
        #else
        phase = .opening
        let session = UUID()
        id = session
        opening = Task { [self] in
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                failPermissions(session, "Allow camera access in Settings.")
                return
            }
            guard !Task.isCancelled, id == session else { return }
            if microphone {
                guard await AVCaptureDevice.requestAccess(for: .audio) else {
                    failPermissions(session, "Allow the microphone or turn off video sound.")
                    return
                }
            }
            guard !Task.isCancelled, id == session else { return }
            let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard access == .authorized || access == .limited else {
                failPermissions(session, "Allow Fieldpin to add photos in Settings.")
                return
            }
            guard !Task.isCancelled, id == session else { return }
            // Authorization sheets briefly deactivate the scene. Never start a
            // session behind another app or while the phone is locked.
            for _ in 0..<20 where UIApplication.shared.applicationState != .active {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            guard !Task.isCancelled, id == session else { return }
            guard UIApplication.shared.applicationState == .active else { close(); return }
            gate = SessionGate()
            engine.open(id: session, microphone: microphone, preview: preview) { [weak self] token, event in
                self?.handle(event, for: token)
            }
        }
        #endif
    }

    private func failPermissions(_ session: UUID, _ reason: String) {
        if id == session {
            close()
            settingsNeeded = true
            problem = reason
        }
    }

    func close() {
        guard phase != .off || id != nil else { return }
        opening?.cancel()
        showNotice?.cancel()
        opening = nil
        id = nil
        gate = SessionGate()
        phase = .off
        notice = nil
        receipt = nil
        image = nil
        videoBegan = nil
        UIApplication.shared.isIdleTimerDisabled = false
        engine.close()
    }

    func connectionLost() {
        gate = SessionGate()
        image = nil
        if phase == .video { perform("stop") }
    }

    private func inform(_ text: String) {
        notice = text
        showNotice?.cancel()
        showNotice = Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if !Task.isCancelled { notice = nil }
        }
    }

    private func handle(_ event: CaptureEngine.Event, for token: UUID) {
        guard id == token else { return }
        switch event {
        case let .ready(front, zoom, movie):
            guard UIApplication.shared.applicationState == .active else { close(); return }
            self.front = front
            self.zoom = zoom
            self.movie = movie
            phase = .ready
            UIApplication.shared.isIdleTimerDisabled = true
        case .frame(let encoded):
            if preview { image = (Date(), encoded) }
        case .recording:
            phase = .video
            videoBegan = Date()
        case .saving:
            phase = .busy
            notice = "Saving"
        case .saved:
            phase = .ready
            videoBegan = nil
            receipt = (Date(), "saved")
            inform("Saved to Photos")
        case .error(let text):
            phase = .ready
            videoBegan = nil
            receipt = (Date(), "error")
            inform(text)
        case .closed(let reason):
            close()
            problem = reason
        }
    }

    @discardableResult
    func perform(_ action: String, zoom newZoom: Int = 1) -> Bool {
        guard let id, UIApplication.shared.applicationState == .active else { return false }
        if action == "stop" {
            guard phase == .video else { return false }
        } else {
            guard phase == .ready, ["photo", "start", "flip", "zoom"].contains(action),
                  (1...3).contains(newZoom), action != "start" || movie else { return false }
        }
        if action == "flip" || action == "zoom" { image = nil }
        phase = .busy
        receipt = nil
        showNotice?.cancel()
        notice = nil
        engine.capture(action, zoom: newZoom, id: id)
        return true
    }

    func handle(_ packet: Packet, link: WatchLink) {
        guard packet.peer == .stillcue else { return }
        let active = showing && UIApplication.shared.applicationState == .active
        var fields = packet.reply("camera", session: active ? gate.id : 0)
        guard active else {
            fields["mode"] = "off"
            link.send(fields, to: .stillcue, transient: true)
            return
        }
        let now = Date()
        var rejected = false
        if packet.operation != "sync" && packet.operation != "frame" {
            if !gate.consume(packet) || !perform(packet.operation, zoom: packet.value ?? 1) {
                rejected = true
            }
        }
        fields["mode"] = phase == .video ? "video" : phase == .busy ? "busy" : "ready"
        fields["front"] = front ? 1 : 0
        fields["z"] = zoom
        fields["movie"] = movie ? 1 : 0
        fields["preview"] = preview ? 1 : 0
        fields["seconds"] = Int(max(0, now.timeIntervalSince(videoBegan ?? now)))
        if rejected { fields["result"] = "check" }
        else if let receipt, now.timeIntervalSince(receipt.0) < 6 { fields["result"] = receipt.1 }
        if preview, let image, packet.operation == "frame", packet.session == gate.id,
           (0..<2.5).contains(now.timeIntervalSince(image.0)) {
            fields["pic"] = image.1
        }
        link.send(fields, to: .stillcue, transient: true)
    }
}
