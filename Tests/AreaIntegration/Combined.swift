import Foundation

func CLLocationCoordinate2DIsValid(_ coordinate: CLLocationCoordinate2D) -> Bool {
    (-90...90).contains(coordinate.latitude) && (-180...180).contains(coordinate.longitude)
}

extension Fixture {
    static let registration = root.appending(path: "FieldpinAreaBoundary.active")
    static var marker: Bool {
        get { FileManager.default.fileExists(atPath: registration.path) }
        set {
            precondition(newValue)
            try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try! Data().write(to: registration)
        }
    }
}

@main @MainActor struct Combined {
    typealias Location = CLLocationManager
    static let app = UIApplication.shared
    static let link = WatchLink()
    static let model = AreaModel()
    static let scenario = CommandLine.arguments[1]

    static func check(_ value: @autoclosure () -> Bool, _ message: String, line: UInt = #line) {
        guard value() else {
            print("FAIL \(scenario) line \(line) — \(message)")
            exit(1)
        }
    }

    static func until(_ test: @autoclosure () -> Bool, line: UInt = #line) async {
        let end = ContinuousClock.now.advanced(by: .seconds(4))
        while !test() {
            check(ContinuousClock.now < end, "timed out waiting for state", line: line)
            await Task.yield()
        }
    }

    static func savedBoundary(age: TimeInterval) {
        Fixture.marker = true
        let circle = CLMonitor.CircularGeographicCondition(center: .init(latitude: 0, longitude: 0), radius: 1560)
        Fake.insert(circle, "Prior", .unsatisfied, Date.now.addingTimeInterval(-age))
    }

    static func unlock() async {
        app.isProtectedDataAvailable = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        await Task { @MainActor in }.value
    }

    static func fence() async {
        let target = Fake.fences + 1
        Fake.output?.yield(.init(identifier: "_testFence", state: .unknown, date: .now))
        await until(Fake.fences == target)
    }

    static func main() async throws {
        app.applicationState = .background
        switch scenario {
        case "neverEnabled":
            Location.status = .notDetermined
            app.isProtectedDataAvailable = false
            try Fixture.store(nil)
            model.configure(link)
            model.resume()
            await unlock()
            check(Fake.opens == 0 && !Fixture.marker && Location.requests.isEmpty, "disabled launch opened a monitor")
        case "coldDisable":
            Location.status = .denied
            try Fixture.store(false)
            savedBoundary(age: 30)
            model.configure(link)
            await until(Fake.rows.isEmpty && !Fixture.marker)
            check(Fake.streams == 0 && Location.requests.isEmpty, "cleanup subscribed to location")
        case "freshExit", "keyAfterUnlock", "staleExit":
            try Fixture.store(true)
            savedBoundary(age: scenario == "staleExit" ? 301 : 30)
            app.isProtectedDataAvailable = false
            TestKeychain.current.failRead = scenario == "keyAfterUnlock"
            model.configure(link)
            await Task { @MainActor in }.value
            check(Fake.opens == 0 && Location.requests.isEmpty, "new CLMonitor created before protected data")
            TestKeychain.current.failRead = false
            await unlock()
            await until(Fake.streams == 1)
            check(Fake.additions == 0 && Fake.id == "Prior", "restored region replaced before reading prior exit")
            if scenario == "staleExit" {
                check(Location.requests.isEmpty, "old exit evaluated")
                Fake.send(.satisfied)
                Fake.send(.unsatisfied)
                await fence()
            }
            await until(Location.requests.count == 1)
            check(app.outstanding.count == 1, "no background budget")
            Location.deliver(CLLocation(longitude: 0.001))
            model.resume()
            check(app.outstanding.isEmpty && NearbyMaps.requests == 0 && Location.requests.count == 1, "stale or duplicate exit")
        case "movementBeforeUnlock":
            try Fixture.store(true)
            savedBoundary(age: 30)
            app.isProtectedDataAvailable = false
            model.configure(link)
            await Task { @MainActor in }.value
            check(Fake.opens == 0 && Location.movementStarts == 1,
                  "locked cold start did not arm a separate movement wake")
            Location.move(CLLocation(longitude: 0.03))
            await until(NearbyMaps.pending[1] != nil)
            check(Location.requests.isEmpty && app.outstanding.count == 1,
                  "movement wake did not use fresh precise fix")
            NearbyMaps.finish()
            await until(Fixture.current == 30_000 && app.outstanding.isEmpty)
            check(Fake.opens == 0 && link.messages.last?.1["op"] as? String == "areaReady",
                  "background replacement depended on unlock or did not signal readiness")
            await unlock()
            await until(Fake.streams == 1)
            let circle = Fake.rows[Fake.id]?.condition as? CLMonitor.CircularGeographicCondition
            check(Fake.rows.count == 1 && circle?.center.longitude == 0.03 && Location.movementStarts == 1,
                  "unlock reinstalled old circle or duplicated wake subscription")
        case "rebind":
            try Fixture.store(true)
            model.configure(link)
            await until(Fake.streams == 1)
            let old = Fake.id
            Fake.send(.unsatisfied)
            await until(Location.requests.count == 1)
            Location.deliver()
            await until(NearbyMaps.pending[1] != nil)
            check(Fixture.current == 0 && Fake.id == old, "changed map or condition before success")
            NearbyMaps.finish()
            await until(Fake.additions == 2 && Fake.reads >= 3)
            let circle = Fake.rows[Fake.id]?.condition as? CLMonitor.CircularGeographicCondition
            check(Fake.rows.count == 1 && circle?.center.longitude == 0.03 && Fake.id != old, "incorrect replacement circle")
            check(Fixture.current == 30_000 && app.outstanding.isEmpty && Fake.streams == 1, "failed handoff")
            Fake.send(.unsatisfied, id: old)
            await fence()
            check(Location.requests.count == 1, "old event reached new map")
            Fake.send(.unsatisfied)
            await until(Location.requests.count == 2)
            Location.deliver(CLLocation(longitude: 0.06))
            check(model.deferred && NearbyMaps.requests == 1, "cooldown skipped")
        case "disableDuringAdd":
            try Fixture.store(true)
            Fake.onAdd = { model.setAutomatic(false) }
            model.configure(link)
            await until(Fake.removals == 1 && !Fixture.marker)
            check(!model.automatic && Fake.streams == 0 && Fake.rows.isEmpty, "in-flight opt-out leaked a subscription")
        case "revokeThenRestore":
            try Fixture.store(true)
            model.configure(link)
            await until(Fake.streams == 1)
            Location.change(.authorizedWhenInUse)
            await until(!Fixture.marker && Fake.rows.isEmpty)
            check(model.coverage == .foreground, "downgrade lost foreground option")
            Location.change(.authorizedAlways)
            await until(Fake.streams == 2)
            check(Fake.opens == 1 && Fake.rows.count == 1 && model.coverage == .background, "duplicate controller")
        case "failThenResume":
            try Fixture.store(true)
            Fake.failAdd = true
            model.configure(link)
            await until(model.coverage == .failed && !Fixture.marker)
            Fake.failAdd = false
            model.resume()
            await until(Fake.streams == 1)
            check(Fake.rows.count == 1 && model.coverage == .background, "recovery did not rearm")
        case "stopDuringFix":
            try Fixture.store(true)
            model.configure(link)
            await until(Fake.streams == 1)
            Fake.send(.unsatisfied)
            await until(Location.requests.count == 1)
            model.setAutomatic(false)
            Location.deliver()
            await until(!Fixture.marker && Fake.rows.isEmpty)
            check(!model.busy && app.outstanding.isEmpty && NearbyMaps.requests == 0, "late fix survived opt-out")
        case "workoutDuringRefresh":
            try Fixture.store(true)
            model.configure(link)
            await until(Fake.streams == 1)
            let old = Fake.id
            model.setWorkoutSync(true)
            await fence()
            check(Fake.id == old && Fake.additions == 1 && Location.requests.isEmpty &&
                  link.messages.map(\.0) == [.wayrun], "field toggle changed boundary or sent a primary hint")
            Fake.send(.unsatisfied)
            await until(Location.requests.count == 1)
            Location.deliver()
            await until(NearbyMaps.pending[1] != nil)
            link.messages.removeAll()
            model.setWorkoutSync(false)
            check(model.automatic && model.busy && Fake.id == old, "field opt-out canceled automatic refresh")
            NearbyMaps.finish()
            await until(Fake.additions == 2 && !model.busy)
            check(!model.workoutSync && model.automatic && Fixture.current == 30_000 &&
                  link.messages.map(\.0) == [.wayloom] && link.opens == 0 && app.outstanding.isEmpty,
                  "replacement hinted a disabled field or failed to rearm")
        default: fatalError("Unknown scenario")
        }
        check(Location.promptCount == 0, "implicit authorization prompt")
        print("PASS", scenario)
    }
}
