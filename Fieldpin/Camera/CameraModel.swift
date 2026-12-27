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
    @Published private(set) var zoom = 10
    @Published private(set) var limits = ZoomScale(minimum: 1, maximum: 3, current: 1, multiplier: 1)
    @Published private(set) var device: AVCaptureDevice?
    @Published private(set) var movie = false
    @Published private(set) var videoBegan: Date?
    @Published private(set) var notice: String?
    private struct Preference: Codable {
        var watch: Data
        var preview: Bool
    }
    private var preference: Preference?
    private var target: Data?
    var usingWatch: Bool { target != nil }

    @Published var preview = true {
        didSet {
            if var prior = preference, preview != prior.preview {
                prior.preview = preview
                remember(prior)
            }
        }
    }
    @Published private(set) var sendingPreview = false
    private var requestedPreview = false
    @Published var microphone = false
    @Published var problem: String?
    @Published var settingsNeeded = false

    private var gate = SessionGate()
    // A watch-enabled session can still have a movie started on the phone.
    private enum WatchMovie { case none, requested, disconnected }
    private var watchMovie = WatchMovie.none
    private var opening: Task<Void, Never>?
    private var id: UUID?
    private struct Sample {
        let time: Date
        let variants: [Int: String]
        var source: ViewfinderSample?
    }
    private let finder = FinderLink()
    private var sequence: ViewfinderSequence?
    private var preparing: Task<Void, Never>?
    private var budget = ViewfinderJPEG.maxBytes
    private var sentAt: Date?
    private var lastWasPatch = false
    private var recent = [Sample]()
    private var image: Sample? {
        didSet { if image == nil { recent.removeAll(keepingCapacity: true) } }
    }
    private var widerTransfers = true
    private var format: CameraFeed.Format?
    private var feed: CameraFeed?
    private var feedReady = false
    private weak var recipient: WatchLink?
    private var transmission = UUID()
    private var receipt: (Date, String)?
    private var showNotice: Task<Void, Never>?

    var showing: Bool { phase == .ready || phase == .busy || phase == .video }

    // Consent belongs to the chosen watch. A new pairing never inherits
    // camera access or the quick-open shortcut from the previous one.
    func selectWatch(_ watch: Data?) {
        if let target, target != watch { close() }
        preference = nil
        preview = true
        guard let watch else { return }
        if let data = try? PrivateStore.load(.camera),
           let saved = try? JSONDecoder().decode(Preference.self, from: data), saved.watch == watch {
            preference = saved
            preview = saved.preview
        }
    }

    private func remember(_ settings: Preference) {
        do {
            try PrivateStore.save(JSONEncoder().encode(settings), in: .camera)
            preference = settings
        } catch {
            preference = nil
            try? PrivateStore.delete(.camera)
        }
    }

    func quickOpen(on link: WatchLink) {
        guard let watch = link.identity, link.connected, preference?.watch == watch,
              UIApplication.shared.applicationState == .active,
              AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
              PHPhotoLibrary.authorizationStatus(for: .addOnly) == .authorized else { return }
        open(watch: watch)
    }

    func open(watch: Data? = nil) {
        guard phase == .off else { return }
        problem = nil
        settingsNeeded = false
        #if targetEnvironment(simulator)
        problem = "Use a physical iPhone to take photos and videos."
        return
        #else
        target = watch
        requestedPreview = watch != nil && preview
        budget = ViewfinderJPEG.maxBytes
        widerTransfers = true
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
            engine.open(id: session, microphone: microphone, preview: requestedPreview) { [weak self] token, event in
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
        stopFeed()
        opening?.cancel()
        showNotice?.cancel()
        opening = nil
        id = nil
        gate = SessionGate()
        watchMovie = .none
        target = nil
        requestedPreview = false
        sendingPreview = false
        phase = .off
        device = nil
        notice = nil
        receipt = nil
        image = nil
        format = nil
        videoBegan = nil
        UIApplication.shared.isIdleTimerDisabled = false
        engine.close()
    }

    func connectionLost() {
        stopFeed()
        engine.suspendFrames()
        format = nil
        gate = SessionGate()
        image = nil
        if watchMovie == .requested { watchMovie = .disconnected }
        stopDisconnectedMovie()
    }

    // A disconnect can precede AVCapture's didStartRecording. Keep that
    // cancellation through a reconnect, then stop exactly once when possible.
    private func stopDisconnectedMovie() {
        guard watchMovie == .disconnected, phase == .video else { return }
        if !perform("stop") { close() }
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
        case let .ready(device, zoom, movie):
            guard UIApplication.shared.applicationState == .active else { close(); return }
            if let target, preference?.watch != target {
                remember(Preference(watch: target, preview: preview))
            }
            self.device = device
            self.front = device.position == .front
            self.zoom = zoom.current
            self.limits = zoom
            self.movie = movie
            phase = .ready
            UIApplication.shared.isIdleTimerDisabled = true
            fieldSignal("lensReady")
        case .magnification(let actual):
            zoom = actual
            fieldSignal("zoomChanged")
        case .noPreview:
            requestedPreview = false
            sendingPreview = false
            image = nil
            stopFeed()
        case .finder(let time, let shot):
            if requestedPreview, finder.display == shot.display, phase != .busy,
               UIApplication.shared.applicationState == .active {
                if !sendingPreview { fieldSignal("previewReady"); sendingPreview = true }
                finder.add(shot, at: time)
            }
        case .viewfinder(let time, let source):
            if requestedPreview, format == .jpeg {
                if !sendingPreview { fieldSignal("previewReady"); sendingPreview = true }
                if let image, image.source != nil, feed?.smooth == true {
                    recent.append(image)
                    if recent.count > 3 { recent.removeFirst() }
                }
                image = Sample(time: time, variants: [192: source.scan.base64EncodedString()], source: source)
                sendLatestIfReady()
            }
        case .frame(let time, let variants):
            if requestedPreview, let format, variants[format == .jpeg ? 192 : 48] != nil {
                if !sendingPreview { fieldSignal("previewReady"); sendingPreview = true }
                image = Sample(time: time, variants: variants)
                sendLatestIfReady()
            }
        case .recording:
            phase = .video
            videoBegan = Date()
            stopDisconnectedMovie()
        case .saving:
            watchMovie = .none
            phase = .busy
            notice = "Saving"
        case .saved:
            watchMovie = .none
            fieldSignal("saved")
            phase = .ready
            videoBegan = nil
            receipt = (Date(), "saved")
            inform("Saved to Photos")
        case .error(let text):
            watchMovie = .none
            fieldSignal("cameraError")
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
    func magnify(_ level: Int) -> Bool {
        guard let id, UIApplication.shared.applicationState == .active, phase == .ready || phase == .video,
              (limits.low...limits.high).contains(level) else { return false }
        if zoom != level {
            stopFeed()
            zoom = level
            image = nil
            engine.setZoom(level, id: id)
        }
        return true
    }

    @discardableResult
    func perform(_ action: String) -> Bool {
        perform(action, fromWatch: false)
    }

    private func perform(_ action: String, fromWatch: Bool) -> Bool {
        guard let id, UIApplication.shared.applicationState == .active else { return false }
        if action == "stop" {
            guard phase == .video else { return false }
        } else {
            guard phase == .ready, ["photo", "start", "flip"].contains(action),
                  action != "start" || movie else { return false }
        }
        stopFeed()
        if action == "flip" { image = nil }
        watchMovie = action == "start" && fromWatch ? .requested : .none
        phase = .busy
        receipt = nil
        showNotice?.cancel()
        notice = nil
        engine.capture(action, id: id)
        return true
    }

    func handle(_ packet: Packet, link: WatchLink) {
        guard packet.peer == .stillcue else { return }
        let active = showing && target != nil && link.identity == target &&
            UIApplication.shared.applicationState == .active
        let screen = active && requestedPreview ? FinderFeed.screen(packet, session: gate.id) : nil
        stopFeed(preserving: packet.operation == "frame" ? screen : nil)
        var fields = packet.reply("camera", session: active ? gate.id : 0)
        guard active else {
            fields["mode"] = "off"
            link.send(fields, to: .stillcue, transient: true)
            return
        }
        let now = Date()
        var rejected = false
        if packet.operation != "sync" && packet.operation != "frame" {
            fieldSignal(packet.zoomTenths != nil ? "zoomRequest" : "actionRequest")
            if !gate.consume(packet) {
                fieldSignal(packet.session != gate.id ? "sessionMismatch" : "timingOrDuplicate")
                rejected = true
            } else if !(packet.zoomTenths.map { magnify($0) } ?? perform(packet.operation, fromWatch: true)) {
                fieldSignal("cameraBusy")
                rejected = true
            } else {
                fieldSignal("actionStarted")
            }
        }
        fields["mode"] = phase == .video ? "video" : phase == .busy ? "busy" : "ready"
        fields["front"] = front ? 1 : 0
        fields["z"] = min(3, max(1, (zoom + 5) / 10))
        fields["level"] = zoom
        fields["lo"] = limits.low
        fields["hi"] = limits.high
        fields["movie"] = movie ? 1 : 0
        fields["preview"] = requestedPreview ? 1 : 0
        if requestedPreview {
            fields["codec"] = 2
            fields["tiles"] = 1
            if packet.operation == "sync" {
                fields["wire"] = 1
                fields["motion"] = 1
            }
            #if FIELD_RADIO_CHECK
            if packet.operation == "sync" { fields["bench"] = 1 }
            if packet.session == gate.id, let stats = packet.previewPaints {
                previewReport(frames: stats.frames, milliseconds: stats.milliseconds)
            }
            #endif
            if let id, let screen {
                if packet.operation == "sync" {
                    fields["detail"] = 1
                    fields["probe"] = FinderFeed.probe
                }
                image = nil
                format = nil
                finder.warm(screen)
                engine.requestFrames(id: id, native: true, budget: budget, display: screen)
            } else if let id, let selected = CameraFeed.requestedFormat(packet, session: gate.id) {
                if selected != format {
                    image = nil
                    format = selected
                }
                engine.requestFrames(id: id, native: selected == .jpeg, budget: budget)
            }
        }
        fields["seconds"] = Int(max(0, now.timeIntervalSince(videoBegan ?? now)))
        if rejected { fields["result"] = "check" }
        else if let receipt, now.timeIntervalSince(receipt.0) < 6 { fields["result"] = receipt.1 }
        if screen != nil, phase != .busy, link.connected, let id,
           let stream = FinderFeed(packet, session: gate.id, now: now) {
            finder.start(stream, headers: fields, on: link) { [weak self, weak link] in
                guard let self, self.id == id, self.requestedPreview, self.showing, self.phase != .busy,
                      self.gate.id == stream.session, self.target != nil,
                      let link, self.target == link.identity, link.connected else { return false }
                return UIApplication.shared.applicationState == .active
            }
            return
        }
        if sendingPreview, let image, packet.operation == "frame", packet.session == gate.id,
           let side = packet.value, (0..<1).contains(now.timeIntervalSince(image.time)), phase != .busy {
            if let permission = CameraFeed(packet: packet, session: gate.id, sample: image.time, now: now),
               let bytes = image.variants[side] {
                if permission.binary, let scan = image.source?.scan {
                    fields[permission.key] = scan
                    fieldSignal("binaryKey")
                } else {
                    fields[permission.key] = bytes
                    if let probe = permission.probe { fields["probe"] = probe }
                }
                feed = permission
                if permission.regions, let first = image.source {
                    sequence = ViewfinderSequence(first: first)
                }
                recipient = link
                fields["live"] = permission.limit
                lastWasPatch = false
                sentAt = now
                fieldSignal(permission.native ? "jpegSent" : (side == 48 ? "previewSent" : "previewSmall"))
            } else if let rgb = image.variants[side], [24, 32, 48].contains(side), packet.index == nil {
                fields["rgb"] = rgb
            }
            // If the encoder hasn't delivered a matching sample, retain the
            // negotiated codec. The next request takes the newest sample.
        }
        let ticket = transmission
        link.send(fields, to: .stillcue, transient: true) { [weak self] delivered in
            self?.delivered(ticket: ticket, ok: delivered)
        }
    }

    private func stopFeed(preserving screen: Int? = nil) {
        finder.retire(preserving: screen)
        transmission = UUID()
        preparing?.cancel()
        preparing = nil
        sequence = nil
        recent.removeAll(keepingCapacity: true)
        recipient = nil
        feedReady = false
        feed = nil
        sentAt = nil
    }

    private func delivered(ticket: UUID, ok: Bool) {
        guard ticket == transmission, feed != nil else { return }
        guard ok else {
            if feed?.smooth == true && widerTransfers { widerTransfers = false }
            else if feed?.native == true { budget = 970 }
            stopFeed()
            return
        }
        // A tiny patch cannot estimate the cost of a complete frame.
        if feed?.native == true, !lastWasPatch, let sentAt {
            let elapsed = Date().timeIntervalSince(sentAt)
            if elapsed > 0.70 && feed?.smooth == true { widerTransfers = false }
            else if elapsed > 0.75 { budget = max(760, budget - 185) }
            else if elapsed < 0.41 { budget = min(ViewfinderJPEG.maxBytes, budget + 95) }
        }
        feedReady = true
        sendLatestIfReady()
    }

    // At most one image is in flight. Drop superseded samples rather than
    // building a Bluetooth queue that could delay the next shutter command.
    private func sendLatestIfReady() {
        guard let stream = feed, feedReady, preparing == nil else { return }
        guard showing, sendingPreview, phase != .busy, gate.id == stream.session,
              UIApplication.shared.applicationState == .active, stream.active(at: Date()),
              let link = recipient, link.connected, link.identity == target, target != nil else {
            stopFeed()
            return
        }
        guard let image, let bytes = image.variants[stream.side] else { return }
        let ticket = transmission
        if stream.regions, let sequence, let frame = image.source {
            // A single, bounded encode off the main actor. A shutter command,
            // session change or tab switch invalidates the result immediately.
            let rich = stream.smooth && widerTransfers
            let earlier = rich ? recent.last(where: {
                let gap = image.time.timeIntervalSince($0.time)
                return gap >= 0.105 && stream.acceptsEarlier($0.time, sample: image.time)
            }) : nil
            preparing = Task { [weak self] in
                let result = await Task.detached(priority: .userInitiated) {
                    var next = sequence
                    var lead: (Date, Data)?
                    if let earlier, let prior = earlier.source, frame.moved(from: prior) {
                        lead = (earlier.time, prior.scan)
                    }
                    let latest = rich && lead == nil ? frame.detailed() : frame
                    let data = next.encode(latest, index: stream.sent + 1)
                    return (data, next, lead)
                }.value
                guard !Task.isCancelled, let self, ticket == self.transmission else { return }
                self.preparing = nil
                self.deliver(bytes: result.0.base64EncodedString(), time: image.time,
                             sequence: result.1, patch: result.0.first == 1, ticket: ticket, earlier: result.2)
            }
        } else {
            deliver(bytes: bytes, time: image.time, sequence: nil, patch: false, ticket: ticket)
        }
    }

    private func deliver(bytes: String, time: Date, sequence: ViewfinderSequence?, patch: Bool, ticket: UUID,
                         earlier: (Date, Data)? = nil) {
        guard ticket == transmission, var stream = feed, feedReady, showing, sendingPreview,
              phase != .busy, gate.id == stream.session, UIApplication.shared.applicationState == .active,
              let link = recipient, link.connected, link.identity == target, target != nil,
              let packet = stream.next(sample: time, bytes: bytes, earlier: earlier) else { return }
        self.sequence = sequence
        feed = stream
        feedReady = false
        lastWasPatch = patch && packet["prev"] == nil
        sentAt = Date()
        if packet["prev"] != nil { fieldSignal("pairedFrame") }
        fieldSignal(patch ? "regionFrame" : stream.native ? "jpegFrame" : "liveFrame")
        link.send(packet, to: .stillcue, transient: true) { [weak self] success in
            self?.delivered(ticket: ticket, ok: success)
        }
    }
}
