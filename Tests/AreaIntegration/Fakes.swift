import Foundation

// These are only the protocol payload types required by Packet.swift for
// non-map messages. The harness never sends home-control commands.
public struct LightColor {
    public init?(packed: Int) { return nil }
}
public enum HomeChange { case power(Bool), brightness(Int), color(LightColor) }

enum Fixture {
    static let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        .appending(path: CommandLine.arguments[1], directoryHint: .isDirectory)
    static let folder = root.appending(path: "Nearby", directoryHint: .isDirectory)
    static let file = folder.appending(path: "area.json")
    static let identity = Data(repeating: 17, count: 32)
    static let other = Data(repeating: 42, count: 32)
    static func map(_ lon: Int = 0, invalid: Bool = false) -> NearbyArea {
        let line = MapLine(kind: .street, points: [.init(x: 0, y: 0), .init(x: 22, y: 48)])
        return NearbyArea(origin: Projection(latE6: 0, lonE6: lon), radius: 2_000, lines: invalid ? [] : [line])
    }
    struct Record: Codable {
        let area: NearbyArea
        let date: Date
        var recipient: Data?
        var installed: Set<String>
        var automatic: Bool?
        var workout: Bool?
    }
    static func store(_ enabled: Bool?, recipient: Data? = identity, age: TimeInterval = 3600,
                      fieldInstalled: Bool = false) throws {
        TestKeychain.current.values[.areaSync] = enabled == true ? recipient : nil
        let item = Record(area: map(), date: Date.now.addingTimeInterval(-age), recipient: recipient,
                          installed: fieldInstalled ? [Peer.wayloom.rawValue, Peer.wayrun.rawValue] :
                            [Peer.wayloom.rawValue], automatic: enabled)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(item).write(to: file, options: .atomic)
    }
    static func load() throws -> Record { try JSONDecoder().decode(Record.self, from: Data(contentsOf: file)) }
    static var current: Int? { (try? load())?.area.origin.lonE6 }
}

final class TestFiles: @unchecked Sendable {
    static let `default` = TestFiles()
    private let host = FileManager.default
    var locked = false
    var failSave = false
    var failRemoval = false
    var protections: [FileProtectionType] = []

    func fileExists(atPath path: String) -> Bool {
        if path == Fixture.file.path && locked { return false }
        return host.fileExists(atPath: path)
    }

    func createDirectory(at url: URL, withIntermediateDirectories flag: Bool,
                         attributes: [FileAttributeKey: Any]? = nil) throws {
        try host.createDirectory(at: url, withIntermediateDirectories: flag)
    }
    func setAttributes(_ attrs: [FileAttributeKey: Any], ofItemAtPath path: String) throws {
        if failSave { throw CocoaError(.fileWriteOutOfSpace) }
        if let protection = attrs[.protectionKey] as? FileProtectionType { protections.append(protection) }
    }
    func removeItem(at url: URL) throws {
        if failRemoval && url == Fixture.file { throw CocoaError(.fileWriteNoPermission) }
        try host.removeItem(at: url)
    }
}

struct UIBackgroundTaskIdentifier: Hashable {
    let rawValue: Int
    static let invalid = UIBackgroundTaskIdentifier(rawValue: 0)
}

@MainActor final class UIApplication {
    enum State { case active, inactive, background }
    enum BackgroundRefreshStatus { case available, denied, restricted }
    static let shared = UIApplication()
    static let protectedDataDidBecomeAvailableNotification = Notification.Name("TestProtectedDataAvailable")
    var applicationState: State = .active
    var backgroundRefreshStatus: BackgroundRefreshStatus = .available
    var isProtectedDataAvailable = true
    var denyTime = false
    var begins = 0
    private(set) var ended: [UIBackgroundTaskIdentifier] = []
    private(set) var outstanding: [UIBackgroundTaskIdentifier: @MainActor () -> Void] = [:]
    func beginBackgroundTask(withName: String?, expirationHandler: @escaping @MainActor () -> Void) -> UIBackgroundTaskIdentifier {
        begins += 1
        if denyTime { return .invalid }
        let id = UIBackgroundTaskIdentifier(rawValue: begins)
        outstanding[id] = expirationHandler
        return id
    }
    func endBackgroundTask(_ id: UIBackgroundTaskIdentifier) {
        precondition(outstanding.removeValue(forKey: id) != nil, "Background time ended twice")
        ended.append(id)
    }
}

enum CLAuthorizationStatus { case notDetermined, authorizedAlways, authorizedWhenInUse, denied, restricted }
enum CLAccuracyAuthorization { case fullAccuracy, reducedAccuracy }
struct CLLocationCoordinate2D: Sendable { let latitude, longitude: Double }
struct CLLocation {
    let coordinate: CLLocationCoordinate2D
    let horizontalAccuracy: Double
    let timestamp: Date
    init(longitude: Double = 0.03, accuracy: Double = 12, age: Double = 1) {
        coordinate = .init(latitude: 0, longitude: longitude)
        horizontalAccuracy = accuracy
        timestamp = Date.now.addingTimeInterval(-age)
    }
}
let kCLLocationAccuracyNearestTenMeters: Double = 10
let kCLLocationAccuracyHundredMeters: Double = 100
protocol CLLocationManagerDelegate: AnyObject {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager)
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error)
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation])
}
@MainActor final class CLLocationManager {
    static var status = CLAuthorizationStatus.authorizedAlways
    static var accuracy = CLAccuracyAuthorization.fullAccuracy
    static var created: [CLLocationManager] = []
    static var requests: [CLLocationManager] = []
    static var movement: CLLocationManager?
    static var movementStarts = 0, movementStops = 0
    static func significantLocationChangeMonitoringAvailable() -> Bool { true }
    static func move(_ location: CLLocation = CLLocation()) {
        guard let movement else { preconditionFailure("Missing significant-change subscription") }
        movement.delegate?.locationManager(movement, didUpdateLocations: [location])
    }
    static var alwaysPrompts = 0, foregroundPrompts = 0
    static var promptCount: Int { alwaysPrompts + foregroundPrompts }
    static func change(_ status: CLAuthorizationStatus, accuracy: CLAccuracyAuthorization = .fullAccuracy) {
        Self.status = status
        Self.accuracy = accuracy
        for manager in created { manager.delegate?.locationManagerDidChangeAuthorization(manager) }
    }
    static func deliver(_ location: CLLocation? = CLLocation()) {
        guard let manager = requests.last else { preconditionFailure("Missing request") }
        if let location { manager.delegate?.locationManager(manager, didUpdateLocations: [location]) }
        else { manager.delegate?.locationManager(manager, didFailWithError: AreaError.unavailable) }
    }
    var authorizationStatus: CLAuthorizationStatus { Self.status }
    var accuracyAuthorization: CLAccuracyAuthorization { Self.accuracy }
    weak var delegate: CLLocationManagerDelegate?
    var desiredAccuracy: Double = 0
    init() { Self.created.append(self) }
    func requestWhenInUseAuthorization() { Self.foregroundPrompts += 1 }
    func requestAlwaysAuthorization() { Self.alwaysPrompts += 1 }
    func requestLocation() { Self.requests.append(self) }
    func startMonitoringSignificantLocationChanges() {
        Self.movement = self
        Self.movementStarts += 1
    }
    func stopMonitoringSignificantLocationChanges() {
        if Self.movement === self { Self.movement = nil }
        Self.movementStops += 1
    }
    func stopUpdatingLocation() {}
}

#if !TEST_REAL_BOUNDARY
@MainActor final class AreaBoundary {
    typealias Callback = @MainActor () -> Void
    struct Entry {
        let latitude: Double, longitude: Double, radius: Double
        let exit: Callback, fail: Callback
    }
    static var active: Entry?
    static var watches = 0, stops = 0, resumes = 0
    func watch(latitude: Double, longitude: Double, radius: Double, onExit: @escaping Callback, onFailure: @escaping Callback) {
        Self.watches += 1
        Self.active = Entry(latitude: latitude, longitude: longitude, radius: radius, exit: onExit, fail: onFailure)
    }
    func resume(onExit: @escaping Callback, onFailure: @escaping Callback) {
        Self.resumes += 1
        guard let old = Self.active else { onFailure(); return }
        Self.active = Entry(latitude: old.latitude, longitude: old.longitude, radius: old.radius, exit: onExit, fail: onFailure)
    }
    func stop() { Self.active = nil; Self.stops += 1 }
}

#endif

@MainActor final class WatchLink {
    var identity: Data? = Fixture.identity
    var connected = true
    var installed: [UUID: Bool] = [:]
    var opens = 0
    var messages: [(Peer, [String: Any])] = []
    func openMap() { opens += 1 }
    func send(_ fields: [String: Any], to peer: Peer, transient: Bool) {
        precondition(transient)
        messages.append((peer, fields))
    }
}

// The fake never contacts a provider. It deliberately allows late results
// after cancellation so generation checks are exercised independently.
@MainActor enum NearbyMaps {
    typealias Request = CheckedContinuation<NearbyArea, any Error>
    static var requests = 0, returned = 0
    static var pending: [Int: Request] = [:]
    static func download(latitude: Double, longitude: Double,
                         progress: @escaping @Sendable (Int) async -> Void) async throws -> NearbyArea {
        try Task.checkCancellation()
        requests += 1
        let id = requests
        await progress(3)
        defer { returned += 1 }
        let value = try await withCheckedThrowingContinuation { pending[id] = $0 }
        await progress(9)
        return value
    }
    static func finish(_ id: Int = 1, with value: NearbyArea? = Fixture.map(30_000)) {
        guard let item = pending.removeValue(forKey: id) else { preconditionFailure("No request") }
        if let value { item.resume(returning: value) }
        else { item.resume(throwing: AreaError.unavailable) }
    }
}

// A process-local substitute for the app's Keychain interface.
final class TestKeychain: @unchecked Sendable {
    static let current = TestKeychain()
    var values: [PrivateStore.Slot: Data] = [:]
    var failRead = false, failSave = false, failDelete = false
}
enum PrivateStore {
    enum Slot: String { case watch, home, handoff, camera, areaSync, workoutSync }
    enum Failure: Error { case unavailable }
    static func load(_ slot: Slot) throws -> Data? {
        if TestKeychain.current.failRead { throw Failure.unavailable }
        return TestKeychain.current.values[slot]
    }
    static func save(_ data: Data, in slot: Slot) throws {
        if TestKeychain.current.failSave { throw Failure.unavailable }
        TestKeychain.current.values[slot] = data
    }
    static func delete(_ slot: Slot) throws {
        if TestKeychain.current.failDelete { throw Failure.unavailable }
        TestKeychain.current.values[slot] = nil
    }
}
