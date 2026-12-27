import FieldpinKit
import Foundation

/// One outstanding transfer, one draft canvas and five recent exposures.
/// The current camera session is checked again after asynchronous encoding.
@MainActor
final class FinderLink {
    private struct Exposure: Sendable {
        let time: Date
        let shot: FinderShot
    }
    private var samples = [Exposure]()
    private var canvas = FinderCanvas()
    private var painted: Date?
    private weak var canvasLink: WatchLink?
    private var canvasSession: Int?
    private var feed: FinderFeed?
    private var opening: [String: Any]?
    private var preparing: Task<Void, Never>?
    private var expiry: Task<Void, Never>?
    // A new grant supersedes the encoder, but it cannot cancel an SDK send.
    // Keep the radio slot independent of the current camera/grant token.
    private var inFlight: UUID?
    private var watchdog: Task<Void, Never>?
    private var lastSubmission: ContinuousClock.Instant?
    private var idleWake: Task<Void, Never>?
    private var token = UUID()
    private weak var link: WatchLink?
    private var allowed: (@MainActor () -> Bool)?
    private(set) var display: Int?

    func retire(preserving width: Int? = nil) {
        token = UUID()
        preparing?.cancel()
        preparing = nil
        expiry?.cancel()
        expiry = nil
        idleWake?.cancel()
        idleWake = nil
        lastSubmission = nil
        feed = nil
        opening = nil
        link = nil
        allowed = nil
        if width == nil || width != display {
            samples.removeAll()
            painted = nil
            canvas = FinderCanvas()
            canvasLink = nil
            canvasSession = nil
            display = nil
        }
    }

    func warm(_ width: Int) {
        display = width
        let ticket = token
        expiry?.cancel()
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self, self.token == ticket else { return }
            self.retire()
        }
    }

    func add(_ shot: FinderShot, at time: Date) {
        guard display == shot.display, samples.last.map({ time > $0.time }) ?? true else { return }
        samples.append(Exposure(time: time, shot: shot))
        if samples.count > 5 { samples.removeFirst(samples.count - 5) }
        pump()
    }

    func start(_ stream: FinderFeed, headers: [String: Any], on link: WatchLink,
               allowed: @escaping @MainActor () -> Bool) {
        guard stream.display == display, allowed() else { retire(); return }
        if feed != nil {
            retire(preserving: stream.display)
            warm(stream.display)
        }
        self.link = link
        self.allowed = allowed
        self.feed = stream
        opening = headers
        pump()
    }

    private func pump() {
        guard let stream = feed, inFlight == nil, preparing == nil else { return }
        let now = Date()
        guard allowed?() == true, stream.active(at: now) else {
            retire(preserving: allowed?() == true ? display : nil)
            // A new grant is required even when the canvas can be reused.
            if let display { warm(display) }
            return
        }
        // Choose the baseline only when the slot opens. An intervening retry
        // without a reference must not erase a newer watch acknowledgement.
        let reuse = stream.sent >= 0 || (stream.reference == canvas.serial &&
            stream.session == canvasSession && canvasLink === link)
        let since = reuse ? (painted ?? .distantPast) : .distantPast
        guard let exposure = samples.last, stream.accepts(exposure.time, at: now),
              exposure.time > since else { return }
        let history = samples.dropLast().filter {
            $0.time > since && exposure.time.timeIntervalSince($0.time) < 0.32
        }.map(\.shot)
        let previous = reuse ? canvas : FinderCanvas()
        let ticket = token
        preparing = Task { [weak self] in
            let draft = await Task.detached(priority: .userInitiated) {
                var next = previous
                let bytes = next.next(exposure.shot, recent: history, regional: true)
                return (next, bytes)
            }.value
            guard !Task.isCancelled, let self, ticket == self.token else { return }
            self.preparing = nil
            guard let bytes = draft.1 else { return }
            self.commit(draft.0, bytes: bytes, time: exposure.time, ticket: ticket)
        }
    }

    private func commit(_ draft: FinderCanvas, bytes: Data, time: Date, ticket: UUID) {
        guard ticket == token, inFlight == nil, var stream = feed, let link, link.connected, allowed?() == true,
              let payload = stream.transmit(bytes, sample: time) else { return }
        // Only a zero-displacement region with no steps or tiles is idle.
        // Discard the tentative feed and canvas together, preserving both
        // numbering sequences. New camera samples can interrupt the wait.
        if opening == nil, payload["end"] == nil, bytes.count == 7, bytes[0] == 2,
           bytes[3] == 128, bytes[4] == 128, bytes[5] == 0, bytes[6] == 0,
           let lastSubmission {
            let due = lastSubmission + .milliseconds(410)
            if ContinuousClock.now < due {
                if idleWake == nil {
                    idleWake = Task { [weak self] in
                        try? await Task.sleep(until: due, clock: .continuous)
                        guard !Task.isCancelled, let self, self.token == ticket else { return }
                        self.idleWake = nil
                        self.pump()
                    }
                }
                if let newest = samples.last, newest.time > time { pump() }
                return
            }
        }
        idleWake?.cancel()
        idleWake = nil
        var fields = opening ?? [:]
        fields.merge(payload, uniquingKeysWith: { _, fresh in fresh })
        opening = nil
        canvas = draft
        canvasLink = link
        canvasSession = stream.session
        painted = time
        feed = stream
        lastSubmission = .now
        let transfer = UUID()
        inFlight = transfer
        // One full grant plus a margin. A missing SDK callback must not
        // permanently block a later grant, or replay an expired one.
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.complete(transfer, ticket: ticket, ok: false)
        }
        fieldSignal(bytes.first == 3 ? "jpegFrame" : "regionFrame")
        link.send(fields, to: .stillcue, transient: true) { [weak self] ok in
            self?.complete(transfer, ticket: ticket, ok: ok)
        }
    }

    private func complete(_ transfer: UUID, ticket: UUID, ok: Bool) {
        guard inFlight == transfer else { return }
        inFlight = nil
        watchdog?.cancel()
        watchdog = nil
        if !ok && token == ticket { retire(); return }
        // A retired grant can release only its own physical slot. The newest
        // grant still has to pass the deadline, sample and permission checks.
        pump()
    }
}
