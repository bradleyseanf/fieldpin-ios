import Foundation

@main @MainActor struct Tests {
    static let subject = AreaBoundary()
    static let app = UIApplication.shared
    static var exits = 0, errors = 0, old = 0
    static let scenario = CommandLine.arguments[1]

    static func watch(_ radius: Double = 800, using instance: AreaBoundary? = nil) {
        (instance ?? subject).watch(latitude: 0, longitude: 0, radius: radius,
                       onExit: { exits += 1 }, onFailure: { errors += 1 })
    }

    static func resume() {
        subject.resume(onExit: { exits += 1 }, onFailure: { errors += 1 })
    }

    static func until(_ predicate: @autoclosure () -> Bool, line: UInt = #line) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !predicate() {
            if ContinuousClock.now >= deadline {
                print("FAIL \(scenario) at Main.swift line \(line)")
                exit(1)
            }
            await Task.yield()
        }
    }

    static func drainEvents() async {
        let target = Fake.fences + 1
        Fake.output?.yield(.init(identifier: "_testFence", state: .unknown, date: .now))
        await until(Fake.fences == target)
    }

    static func stopped() async {
        await until(!Fixture.marker && Fake.rows.isEmpty)
    }

    static func main() async throws {
        switch scenario {
        case "disabled":
            subject.stop()
            AreaBoundary().stop()
            precondition(Fake.opens == 0 && errors == 0)
            resume()
            await until(errors == 1)
            for auth in [CLLocationManager.Auth.notDetermined, .whenInUse, .denied] {
                CLLocationManager.auth = auth
                let count = errors
                watch()
                await until(errors == count + 1)
            }
            CLLocationManager.auth = .authorizedAlways
            CLLocationManager.accuracy = .reduced
            watch()
            await until(errors == 5)
            precondition(Fake.opens == 0)
            await stopped()
        case "invalid":
            watch(.nan)
            watch(-1)
            watch(0)
            watch(.infinity)
            subject.watch(latitude: 91, longitude: 0, radius: 10, onExit: { exits += 1 }, onFailure: { errors += 1 })
            await until(errors == 5)
            precondition(Fake.opens == 0)
        case "relaunch":
            Fake.seed(age: 8)
            app.isProtectedDataAvailable = false
            resume()
            await until(app.checks >= 2)
            precondition(Fake.opens == 0)
            app.unlock()
            await until(Fake.streams == 1 && exits == 1)
            watch()
            await until(Fake.reads == 2)
            await drainEvents()
            app.isProtectedDataAvailable = false
            resume()
            await until(Fake.reads == 3)
            await drainEvents()
            precondition(Fake.streams == 1 && Fake.additions == 0 && exits == 1)
            subject.stop()
            await stopped()
        case "stale":
            Fake.seed(age: 301)
            resume()
            await until(Fake.streams == 1)
            precondition(exits == 0 && Fake.additions == 0)
            Fake.send(.unsatisfied, age: -60)
            Fake.send(.unsatisfied, age: 600)
            Fake.send(.unknown)
            Fake.send(.satisfied)
            await drainEvents()
            precondition(exits == 0)
            Fake.send(.unsatisfied)
            await drainEvents()
            precondition(exits == 1 && errors == 0)
        case "rapid":
            watch()
            watch(900)
            subject.stop()
            precondition(Fake.opens == 0)
            Fake.onOpen = { watch(700, using: AreaBoundary()) }
            Fake.onAdd = { watch(650) }
            watch()
            await until(Fake.streams == 1)
            precondition(Fake.radius == 650 && Fake.additions == 2 && Fake.removals == 1)
            let content = try Data(contentsOf: Fixture.file)
            let attributes = try Fixture.file.resourceValues(forKeys: [.isExcludedFromBackupKey])
            precondition(content.isEmpty && attributes.isExcludedFromBackup == true)
            let previous = Fake.id
            watch(600)
            await until(Fake.radius == 600)
            precondition(previous != Fake.id && Fake.streams == 1)
            Fake.send(.unsatisfied, id: previous)
            await drainEvents()
            precondition(exits == 0 && errors == 0)
            Fake.send(.unsatisfied)
            await until(exits == 1)
            subject.stop()
            watch(600)
            await until(Fake.streams == 2)
            precondition(Fake.radius == 600 && errors == 0)
            Fake.send(.unsatisfied)
            await drainEvents()
            precondition(exits == 2)
        case "disableDuringAdd":
            Fake.onAdd = { subject.stop() }
            watch()
            await until(Fake.removals == 1)
            await stopped()
            precondition(Fake.opens == 1 && Fake.streams == 0 && exits == 0 && errors == 0)
        case "disableDuringRead":
            Fake.seed(age: 1)
            Fake.onRecord = { subject.stop() }
            resume()
            await stopped()
            precondition(exits == 0 && errors == 0 && Fake.streams == 0)
        case "coldStop":
            Fake.seed(age: 8)
            app.isProtectedDataAvailable = false
            CLLocationManager.auth = .denied
            subject.stop()
            await until(app.checks >= 3)
            precondition(Fake.opens == 0 && Fixture.marker)
            app.unlock()
            await stopped()
            precondition(Fake.opens == 1 && Fake.streams == 0 && errors == 0)
        case "lockedCancel":
            app.isProtectedDataAvailable = false
            watch()
            await until(app.checks >= 2)
            subject.stop()
            app.unlock()
            resume()
            await until(errors == 1)
            precondition(Fake.opens == 0)
            await stopped()
        case "failure":
            Fake.failAdd = true
            watch()
            await until(errors == 1)
            await stopped()
            precondition(Fake.streams == 0)
            Fake.failAdd = false
            watch()
            await until(Fake.streams == 1)
            Fake.send(.unmonitored)
            await until(errors == 2)
            await stopped()
            watch()
            await until(Fake.streams == 2)
            Fake.output?.finish()
            await until(errors == 3)
            await stopped()
        case "lostRecord":
            Fixture.marker = true
            resume()
            await until(errors == 1)
            await stopped()
            precondition(Fake.opens == 1 && Fake.streams == 0 && Fake.additions == 0)
        case "swappedCallbacks":
            subject.watch(latitude: 0, longitude: 0, radius: 800, onExit: { old += 1 }, onFailure: { old += 1 })
            await until(Fake.streams == 1)
            watch(using: AreaBoundary())
            await until(Fake.reads == 2)
            Fake.send(.unsatisfied)
            await until(exits == 1)
            precondition(old == 0 && errors == 0 && Fake.additions == 1 && Fake.streams == 1)
            Fake.send(.satisfied)
            Fake.send(.unsatisfied)
            subject.stop()
            await stopped()
            precondition(exits == 1)
        case "resumeDuringReplace":
            watch()
            await until(Fake.streams == 1)
            Fake.onRemove = { resume() }
            watch(700)
            await until(Fake.radius == 700)
            precondition(Fake.additions == 2 && errors == 0 && exits == 0)
            watch(600)
            resume()
            await until(Fake.radius == 600)
            precondition(Fake.additions == 3 && errors == 0 && exits == 0)
        case "edge":
            watch()
            await until(Fake.streams == 1)
            Fake.send(.unsatisfied, age: 4)
            Fake.send(.unsatisfied, age: 3)
            Fake.send(.unknown, age: 2)
            Fake.send(.unsatisfied, age: 1)
            await drainEvents()
            precondition(exits == 1)
            Fake.send(.satisfied, age: 20)
            Fake.send(.unsatisfied, age: 0.9)
            await drainEvents()
            precondition(exits == 1)
            Fake.send(.satisfied, age: 0.8)
            Fake.send(.unsatisfied, age: 0.7)
            await drainEvents()
            precondition(exits == 2 && errors == 0)
        case "callbackStop":
            Fake.seed(age: 1)
            subject.resume(onExit: { exits += 1; subject.stop() }, onFailure: { errors += 1 })
            await stopped()
            precondition(exits == 1 && errors == 0 && Fake.streams == 0)
        case "streamFailure":
            watch()
            await until(Fake.streams == 1)
            Fake.output?.finish(throwing: CancellationError())
            await until(errors == 1)
            await stopped()
            watch()
            await until(Fake.streams == 2)
            var event = CLMonitor.Event(identifier: Fake.id, state: .unsatisfied, date: .now)
            event.conditionLimitExceeded = true
            Fake.output?.yield(event)
            await until(errors == 2)
            await stopped()
            precondition(exits == 0)
        case "arrivesDuringRead":
            watch()
            await until(Fake.streams == 1)
            Fake.onRecord = { Fake.send(.unsatisfied) }
            resume()
            await until(exits == 1)
            precondition(errors == 0)
        case "revoked":
            Fake.onOpen = { CLLocationManager.auth = .denied }
            watch()
            await until(errors == 1)
            precondition(Fake.additions == 0 && Fake.streams == 0)
            await stopped()
        case "markerFailure":
            try Data().write(to: Fixture.directory.deletingLastPathComponent().appending(path: "markerFailure"))
            watch()
            await until(errors == 1)
            precondition(Fake.additions == 0 && Fake.streams == 0)
            await stopped()
        default: fatalError(scenario)
        }
        print("PASS", scenario)
    }
}
