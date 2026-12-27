import CoreLocation
import Foundation
import UIKit

/// One app-wide, opt-in boundary. The owner supplies the saved map's rounded
/// center and remains responsible for consent and requesting authorization.
/// Capture the owner weakly in the callbacks. Call stop on opt-out and on a
/// disabled launch so cleanup interrupted by process termination can finish.
@MainActor
final class AreaBoundary {
    typealias Callback = @MainActor () -> Void

    // Opening the same monitor twice is invalid, even during async creation.
    // All owners and scene instances use one serialized controller.
    private static let controller = BoundaryController()

    func watch(latitude: Double, longitude: Double, radius: Double,
               onExit: @escaping Callback, onFailure: @escaping Callback) {
        let center = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        guard CLLocationCoordinate2DIsValid(center), radius.isFinite, radius > 0 else {
            stop()
            onFailure()
            return
        }
        Self.controller.configure(circle: .init(center: center, radius: radius),
                                  onExit: onExit, onFailure: onFailure)
    }

    /// Reattach on an opted-in launch, without opening the saved map.
    /// Fails if the original condition is missing. Never invent a new center.
    func resume(onExit: @escaping Callback, onFailure: @escaping Callback) {
        Self.controller.configure(circle: nil, onExit: onExit, onFailure: onFailure)
    }

    func stop() { Self.controller.stop() }
}

@MainActor
private final class BoundaryController {
    typealias Circle = CLMonitor.CircularGeographicCondition
    typealias Callback = AreaBoundary.Callback

    private struct Request {
        let circle: Circle?
        let exit: Callback
        let failure: Callback
    }

    private lazy var permissions = CLLocationManager()
    private var monitor: CLMonitor?
    private var reader: Task<Void, Never>?
    private var unlock: Task<Void, Never>?
    private var pending: Request?
    private var clearing = false
    private var running = false
    private var revision = 0
    private var active: (id: String, exit: Callback, failure: Callback)?
    private var transition: (id: String, date: Date, outside: Bool)?
    private var arrivals: [String: CLMonitor.Event] = [:]

    func configure(circle: Circle?, onExit: @escaping Callback, onFailure: @escaping Callback) {
        revision &+= 1
        active = nil
        // A launch-time resume can update callbacks while a save is in flight.
        // Preserve that new circle instead of reverting to the old record.
        pending = Request(circle: circle ?? pending?.circle, exit: onExit, failure: onFailure)
        schedule()
    }

    func stop() {
        revision &+= 1
        active = nil
        pending = nil
        transition = nil
        arrivals.removeAll()
        reader?.cancel()
        // On a locked cold launch defer the cleanup flag read until unlock.
        clearing = clearing || reader != nil || !UIApplication.shared.isProtectedDataAvailable ||
            BoundaryRegistration.exists
        schedule()
    }

    // Only this worker mutates the system register. A stop is a barrier even
    // when another watch arrives during an in-flight open, add or removal.
    private func schedule() {
        guard !running, clearing || pending != nil else { return }
        running = true
        Task {
            defer { running = false }
            while clearing || pending != nil {
                if monitor == nil {
                    guard UIApplication.shared.isProtectedDataAvailable else {
                        waitForUnlock()
                        return
                    }
                    if clearing, !BoundaryRegistration.exists {
                        clearing = false
                        continue
                    }
                    if !clearing, let request = pending {
                        guard request.circle != nil || BoundaryRegistration.exists, authorized else {
                            fail(request)
                            continue
                        }
                    }
                    monitor = await CLMonitor("FieldpinAreaBoundary")
                    continue
                }
                guard let monitor else { return }
                if clearing {
                    for id in await monitor.identifiers { await monitor.remove(id) }
                    await reader?.value
                    reader = nil
                    if await monitor.identifiers.isEmpty { BoundaryRegistration.remove() }
                    clearing = false
                } else if let request = pending {
                    await apply(request, to: monitor, at: revision)
                }
            }
        }
    }

    // CLMonitor.h requires available protected data before creating a monitor.
    // An existing listener can continue without reading a protected map file.
    private func waitForUnlock() {
        guard unlock == nil else { return }
        unlock = Task {
            let changes = NotificationCenter.default.notifications(
                named: UIApplication.protectedDataDidBecomeAvailableNotification)
            if !UIApplication.shared.isProtectedDataAvailable {
                for await _ in changes where UIApplication.shared.isProtectedDataAvailable { break }
            }
            guard !Task.isCancelled else { return }
            unlock = nil
            schedule()
        }
    }

    private var authorized: Bool {
        permissions.authorizationStatus == .authorizedAlways && permissions.accuracyAuthorization == .fullAccuracy
    }

    private func apply(_ request: Request, to monitor: CLMonitor, at token: Int) async {
        guard authorized, request.circle != nil || BoundaryRegistration.exists else { fail(request); return }
        do { try BoundaryRegistration.prepare() }
        catch { fail(request); return }
        let ids = await monitor.identifiers
        guard token == revision else { return }
        if ids.count == 1, let id = ids.first,
           let record = await monitor.record(for: id),
           let existing = record.condition as? Circle,
           request.circle.map({ matches(existing, $0) }) ?? true {
            guard token == revision else { return }
            listen(request, id: id, monitor: monitor, last: record.lastEvent)
            return
        }
        guard token == revision else { return }
        guard let circle = request.circle else { fail(request); return }
        for old in ids {
            await monitor.remove(old)
            guard token == revision else { return }
        }
        if !ids.isEmpty {
            let cleared = await monitor.identifiers.isEmpty
            guard token == revision else { return }
            guard cleared else { fail(request); return }
        }
        guard authorized else { fail(request); return }
        // A fresh ID prevents queued events for a retired circle from being
        // attributed to its replacement. At most one condition is installed.
        let id = "Area" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        await monitor.add(circle, identifier: id, assuming: .satisfied)
        guard token == revision else { return }
        let record = await monitor.record(for: id)
        guard token == revision else { return }
        guard let record else { fail(request); return }
        listen(request, id: id, monitor: monitor, last: record.lastEvent)
    }

    private func matches(_ lhs: Circle, _ rhs: Circle) -> Bool {
        lhs.center.latitude == rhs.center.latitude &&
        lhs.center.longitude == rhs.center.longitude &&
        lhs.radius == rhs.radius
    }

    private func listen(_ request: Request, id: String, monitor: CLMonitor, last: CLMonitor.Event) {
        guard authorized else { fail(request); return }
        pending = nil
        active = (id, request.exit, request.failure)
        // A live event can race a record read when rebinding the same circle.
        let recent = arrivals[id]
        arrivals.removeAll()
        if let recent, recent.date >= last.date { receive(recent) }
        else { receive(last) }
        guard reader == nil, active?.id == id else { return }
        reader = Task {
            guard !Task.isCancelled else { return }
            do {
                for try await event in await monitor.events {
                    guard !Task.isCancelled else { return }
                    receive(event)
                }
            } catch {
                // A thrown error and unexpected end both mean events stopped.
            }
            guard !Task.isCancelled else { return }
            reader = nil
            if let failure = active?.failure {
                stop()
                failure()
            }
        }
    }

    private func receive(_ event: CLMonitor.Event) {
        if pending != nil, !clearing {
            if let old = arrivals[event.identifier], old.date > event.date { return }
            arrivals[event.identifier] = event
            return
        }
        guard let active, event.identifier == active.id else { return }
        if failed(event) {
            stop()
            active.failure()
            return
        }
        guard event.state == .satisfied || event.state == .unsatisfied else { return }
        // A restored record is a hint for a new location check, never a fix.
        // Ignore old exits, large clock skew and repeats while still outside.
        let age = Date.now.timeIntervalSince(event.date)
        let outside = event.state == .unsatisfied
        guard age >= -5, !outside || age <= 300 else { return }
        let prior = transition?.id == active.id ? transition : nil
        if let prior, event.date < prior.date { return }
        transition = (active.id, event.date, outside)
        if outside, prior?.outside != true { active.exit() }
    }

    private func failed(_ event: CLMonitor.Event) -> Bool {
        if #available(iOS 17.2, *), event.state == .unmonitored { return true }
        guard #available(iOS 18, *) else { return false }
        return event.authorizationDenied || event.authorizationRestricted ||
            event.authorizationDeniedGlobally || event.accuracyLimited || event.conditionUnsupported ||
            event.conditionLimitExceeded || event.persistenceUnavailable || event.serviceSessionRequired
    }

    private func fail(_ request: Request) {
        stop()
        request.failure()
    }
}

// Core Location persists the circle. This empty, device-local file records
// only that cleanup may be needed, never a location or consent decision.
private enum BoundaryRegistration {
    private static let url = URL.applicationSupportDirectory.appending(path: "FieldpinAreaBoundary.active")

    static var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    static func prepare() throws {
        guard !exists else { return }
        var marker = url
        try FileManager.default.createDirectory(at: marker.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data().write(to: marker, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        do { try marker.setResourceValues(values) }
        catch { remove(); throw error }
    }

    static func remove() {
        // If interrupted, a remaining marker makes the next stop retry cleanup.
        try? FileManager.default.removeItem(at: url)
    }
}
