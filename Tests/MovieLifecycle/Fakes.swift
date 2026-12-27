import Foundation
import FieldpinKit

func fieldSignal(_ name: StaticString) {}

@MainActor
final class UIApplication {
    enum State { case active, inactive }
    static let shared = UIApplication()
    var applicationState = State.active
    var isIdleTimerDisabled = false
}

enum Access { case authorized, limited }
struct AVCaptureDevice {
    enum Media { case video, audio }
    enum Position { case front, back }
    let position = Position.back
    static func authorizationStatus(for media: Media) -> Access { .authorized }
    static func requestAccess(for media: Media) async -> Bool { true }
}

enum PHPhotoLibrary {
    enum Mode { case addOnly }
    static func authorizationStatus(for mode: Mode) -> Access { .authorized }
    static func requestAuthorization(for mode: Mode) async -> Access { .authorized }
}

@MainActor
enum PrivateStore {
    enum Key { case camera }
    static var data: Data?
    static func load(_ key: Key) throws -> Data? { data }
    static func save(_ bytes: Data, in key: Key) throws { data = bytes }
    static func delete(_ key: Key) throws { data = nil }
}

@MainActor
final class WatchLink {
    var connected = true
    var identity: Data? = Data([11, 22, 33])
    var replies: [[String: Any]] = []

    func send(_ fields: [String: Any], to peer: Peer, transient: Bool = false,
              completion: @escaping (Bool) -> Void = { _ in }) {
        replies.append(fields)
        completion(connected)
    }
}

@MainActor
final class CaptureEngine {
    enum Event {
        case ready(device: AVCaptureDevice, zoom: ZoomScale, movie: Bool)
        case magnification(Int)
        case frame(Date, [Int: String])
        case viewfinder(Date, ViewfinderSample)
        case finder(Date, FinderShot)
        case noPreview, recording, saving, saved
        case error(String), closed(String)
    }
    typealias Handler = @MainActor @Sendable (UUID, Event) -> Void
    private var callbacks: [(UUID, Handler)] = []
    private(set) var actions: [String] = []
    private(set) var closed = 0

    func open(id: UUID, microphone: Bool, preview: Bool, handler: @escaping Handler) {
        callbacks.append((id, handler))
        let zoom = ZoomScale(minimum: 1, maximum: 3, current: 1, multiplier: 1)
        handler(id, .ready(device: AVCaptureDevice(), zoom: zoom, movie: true))
    }

    // Starting a capture does not deliver its callback. The test chooses
    // whether disconnect, reconnect, close or a new session happens first.
    func capture(_ action: String, id: UUID) {
        precondition(callbacks.last?.0 == id, "Capture used a retired camera session")
        actions.append(action)
    }

    func emit(_ event: Event, from index: Int? = nil) {
        let (id, callback) = callbacks[index ?? callbacks.count - 1]
        callback(id, event)
    }

    func close() { closed += 1 }
    func suspendFrames() {}
    func requestFrames(id: UUID, native: Bool, budget: Int, display: Int? = nil) {}
    func setZoom(_ value: Int, id: UUID) { emit(.magnification(value)) }
}
