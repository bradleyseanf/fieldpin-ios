// Compiled only into the standalone harness. No Core Location, UIKit,
// or application preferences are linked or queried by these tests.
import Foundation

enum Fixture {
    static let directory = URL(fileURLWithPath:CommandLine.arguments[0])
        .deletingLastPathComponent().appending(path: CommandLine.arguments[1], directoryHint: .isDirectory)
    static let file = directory.appending(path: "FieldpinAreaBoundary.active")
    static var marker: Bool {
        get { FileManager.default.fileExists(atPath: file.path) }
        set {
            precondition(newValue)
            try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories:true)
            try! Data().write(to: file)
        }
    }
}
@MainActor
final class UIApplication {
    static let shared = UIApplication()
    static let protectedDataDidBecomeAvailableNotification = Notification.Name("unlock")
    private var available = true
    private(set) var checks = 0
    var isProtectedDataAvailable: Bool {
        get { checks += 1; return available }
        set { available = newValue }
    }
    func unlock() {
        isProtectedDataAvailable = true
        NotificationCenter.default.post(name: Self.protectedDataDidBecomeAvailableNotification, object: nil)
    }
}
struct CLLocationCoordinate2D: Sendable {
    var latitude: Double
    var longitude: Double
}
func CLLocationCoordinate2DIsValid(_ c: CLLocationCoordinate2D) -> Bool {
    (-90...90).contains(c.latitude) && (-180...180).contains(c.longitude)
}
@MainActor
class CLLocationManager {
    enum Auth { case authorizedAlways, whenInUse, denied, notDetermined }
    enum Accuracy { case fullAccuracy, reduced }
    static var auth: Auth = .authorizedAlways
    static var accuracy: Accuracy = .fullAccuracy
    var authorizationStatus: Auth { Self.auth }
    var accuracyAuthorization: Accuracy { Self.accuracy }
}

protocol CLCondition: Sendable {}
actor CLMonitor {
    struct CircularGeographicCondition: CLCondition {
        let center: CLLocationCoordinate2D
        let radius: Double
    }
    struct Record: Sendable {
        let condition: any CLCondition
        var lastEvent: Event
    }
    struct Event: Sendable {
        enum State: Sendable { case unknown, satisfied, unsatisfied, unmonitored }
        let identifier: String
        var state: State
        let date: Date
        var authorizationDenied = false, authorizationRestricted = false, authorizationDeniedGlobally = false
        var accuracyLimited = false, conditionUnsupported = false, conditionLimitExceeded = false
        var persistenceUnavailable = false, serviceSessionRequired = false, insufficientlyInUse = false
    }
    init(_ name: String) async {
        precondition(name == "FieldpinAreaBoundary")
        await MainActor.run {
            Fake.opens += 1
            precondition(Fake.opens == 1, "Duplicate monitor open")
            Fake.onOpen?()
        }
    }
    // A fence is acknowledged only after the real loop has handled every
    // preceding event and asked the iterator for another one.
    struct Events: AsyncSequence, Sendable {
        typealias Element = Event
        let stream: AsyncThrowingStream<Event, any Error>
        struct Iterator: AsyncIteratorProtocol {
            var iterator: AsyncThrowingStream<Event, any Error>.Iterator
            mutating func next() async throws -> Event? {
                while let event = try await iterator.next() {
                    if event.identifier != "_testFence" { return event }
                    await MainActor.run { Fake.fences += 1 }
                }
                return nil
            }
        }
        func makeAsyncIterator() -> Iterator { Iterator(iterator: stream.makeAsyncIterator()) }
    }
    var events: Events {
        get async { Events(stream: await Fake.stream()) }
    }
    var identifiers: [String] {
        get async { await MainActor.run { Array(Fake.rows.keys) } }
    }
    func record(for id: String) async -> Record? {
        await MainActor.run {
            Fake.reads += 1
            let row = Fake.rows[id]
            let hook = Fake.onRecord
            Fake.onRecord = nil
            hook?()
            return row
        }
    }
    func add(_ circle: CircularGeographicCondition, identifier: String, assuming state: Event.State) async {
        await MainActor.run {
            precondition(Fake.rows.isEmpty, "Two conditions registered")
            precondition(state == .satisfied)
            Fake.additions += 1
            if !Fake.failAdd {
                Fake.insert(circle, identifier, state, Date.now.addingTimeInterval(-10))
            }
            let hook = Fake.onAdd
            Fake.onAdd = nil
            hook?()
        }
    }
    func remove(_ id: String) async {
        await MainActor.run {
            Fake.removals += 1
            Fake.rows.removeValue(forKey:id)
            let hook = Fake.onRemove
            Fake.onRemove = nil
            hook?()
        }
    }
}

@MainActor enum Fake {
    typealias Stream = AsyncThrowingStream<CLMonitor.Event, any Error>
    static var opens = 0, additions = 0, removals = 0, streams = 0, fences = 0, reads = 0
    static var rows: [String: CLMonitor.Record] = [:]
    static var output: Stream.Continuation?
    static var failAdd = false
    static var onOpen: (() -> Void)?
    static var onAdd: (() -> Void)?
    static var onRecord: (() -> Void)?
    static var onRemove: (() -> Void)?
    static func stream() -> Stream {
        let pair = Stream.makeStream()
        output = pair.continuation
        streams += 1
        return pair.stream
    }
    static var id: String { rows.keys.first! }
    static var radius: Double? { (rows.values.first?.condition as? CLMonitor.CircularGeographicCondition)?.radius }
    static func insert(_ circle: CLMonitor.CircularGeographicCondition, _ id: String,
                       _ state: CLMonitor.Event.State, _ date: Date) {
        rows[id] = .init(condition: circle, lastEvent: .init(identifier:id, state:state, date:date))
    }
    static func seed(age: Double, state: CLMonitor.Event.State = .unsatisfied) {
        Fixture.marker = true
        insert(.init(center:.init(latitude: 0, longitude: 0), radius: 800),
               "Saved", state, Date.now.addingTimeInterval(-age))
    }
    static func send(_ state: CLMonitor.Event.State, id: String? = nil, age: Double = 0) {
        let key = id ?? self.id
        let event = CLMonitor.Event(identifier:key, state:state, date:.now.addingTimeInterval(-age))
        rows[key]?.lastEvent = event
        output!.yield(event)
    }
}
