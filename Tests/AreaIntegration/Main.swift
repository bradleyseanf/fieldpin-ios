import Foundation

@main @MainActor struct Tests {
    typealias Manager = CLLocationManager
    typealias Boundary = AreaBoundary
    static let app = UIApplication.shared
    static let link = WatchLink()
    static let model = AreaModel()
    static let keys = TestKeychain.current
    static let files = TestFiles.default
    static let scenario = CommandLine.arguments[1]

    static func check(_ condition: @autoclosure () -> Bool, _ reason: String, line: UInt = #line) {
        if !condition() {
            print("FAIL \(scenario) line \(line) — \(reason)")
            exit(1)
        }
    }
    static func until(_ predicate: @autoclosure () -> Bool, line: UInt = #line) async {
        let end = ContinuousClock.now.advanced(by: .seconds(4))
        while !predicate() {
            check(ContinuousClock.now < end, "timed out waiting for model", line: line)
            await Task.yield()
        }
    }
    static func postUnlock() async {
        app.isProtectedDataAvailable = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        await Task { @MainActor in }.value
    }
    static func configured(_ automatic: Bool? = true, age: TimeInterval = 3600) throws {
        try Fixture.store(automatic, age: age)
        model.configure(link)
    }
    static func beginExit() {
        app.applicationState = .background
        model.showMap(false)
        check(Boundary.active != nil, "no boundary armed")
        Boundary.active?.exit()
        check(Manager.requests.count == 1, "exit did not request one fix")
    }
    static func fetching() async {
        beginExit()
        Manager.deliver()
        await until(NearbyMaps.pending[1] != nil)
        check(model.busy && Fixture.current == 0, "old area did not survive an in-flight request")
    }
    static func resolve(_ map: NearbyArea? = Fixture.map(30_000), id: Int = 1, count: Int = 1) async {
        NearbyMaps.finish(id, with: map)
        await until(NearbyMaps.returned >= count)
        await Task { @MainActor in }.value
        await until(!model.busy)
        check(app.outstanding.isEmpty, "background time leaked")
    }
    static func restarted() -> AreaModel {
        let next = AreaModel()
        next.configure(link)
        return next
    }
    static func confirmUnchanged() {
        check(Fixture.current == 0 && model.map?.origin.lonE6 == 0, "prior area replaced")
        check(model.installed(.wayloom), "previous watch installation lost")
    }
    static func packet(explicit: Bool = false, peer: Peer = .wayloom, digest: String? = nil) -> Packet {
        var values: [AnyHashable: Any] = ["v": 1, "op": "area", "id": 1, "sid": 0,
                                         "t": Packet.now, "x": explicit ? 1 : 0]
        if let digest { values["hash"] = digest }
        return Packet(values, from: peer)!
    }

    static func main() async throws {
        switch scenario {
        case "legacy":
            Manager.status = .notDetermined
            try configured(nil, age: 900_000)
            model.resume()
            model.showMap(true)
            model.handle(packet(explicit: true), link: link)
            check(!model.automatic && model.coverage == .disabled, "legacy map opted in")
            check(Manager.promptCount == 0 && Manager.requests.isEmpty && Boundary.watches == 0, "startup asked for permission or location")
            check(NearbyMaps.requests == 0, "unsolicited network work")
        case "disabledMarker":
            try configured(false, age: 900_000)
            model.showMap(true)
            check(Manager.requests.count == 1, "foreground estimate unavailable")
            Manager.deliver(CLLocation(longitude: 0.001))
            model.handle(packet(), link: link)
            check(link.messages.last?.1["pin"] != nil, "foreground estimate not offered")
            app.applicationState = .background
            model.showMap(false)
            model.handle(packet(explicit: true), link: link)
            check(link.messages.last?.1["pin"] == nil, "background response included a pin")
            check(Manager.requests.count == 1 && Manager.promptCount == 0 && NearbyMaps.requests == 0, "disabled estimate caused refresh")
        case "switch":
            Manager.status = .authorizedWhenInUse
            try configured(false)
            model.setAutomatic(true)
            model.setAutomatic(true)
            model.resume()
            check(Manager.alwaysPrompts == 1 && Manager.foregroundPrompts == 0, "wrong number of explicit permission requests")
            check(model.automatic && model.coverage == .foreground && Boundary.active == nil, "When In Use armed the monitor")
            Manager.change(.authorizedAlways)
            check(model.coverage == .background && Boundary.watches == 1, "Always did not arm")
            model.resume()
            check(Boundary.watches == 1, "duplicate arm")
            Manager.change(.authorizedWhenInUse)
            check(model.coverage == .foreground && Boundary.active == nil, "downgrade left monitor armed")
            model.setAutomatic(false)
            Manager.change(.authorizedAlways)
            let next = restarted()
            check(!next.automatic && Boundary.active == nil && Manager.promptCount == 1, "disabled restart prompted or armed")
        case "firstPermission":
            Manager.status = .notDetermined
            try configured(false)
            check(Manager.promptCount == 0, "startup prompt")
            model.setAutomatic(true)
            check(Manager.foregroundPrompts == 1 && Manager.alwaysPrompts == 0, "initial request not tied to explicit choice")
            Manager.change(.authorizedWhenInUse)
            model.resume()
            check(Manager.promptCount == 1 && Boundary.watches == 0, "passive location escalation")
        case "noGrant":
            Manager.status = .notDetermined
            try configured()
            model.resume()
            model.showMap(true)
            check(Boundary.active == nil && Manager.requests.isEmpty && Manager.promptCount == 0, "persisted preference prompted on launch")
            Manager.change(.denied)
            Manager.change(.restricted)
            Manager.change(.authorizedAlways, accuracy: .reducedAccuracy)
            check(Boundary.watches == 0 && Manager.promptCount == 0, "insufficient precision or authorization")
            app.backgroundRefreshStatus = .denied
            Manager.change(.authorizedAlways)
            check(Boundary.watches == 0 && model.coverage == .foreground, "disabled app refresh ignored")
        case "backgroundSuccess":
            try configured()
            check(Boundary.active?.latitude == 0 && Boundary.active?.longitude == 0 && Boundary.active?.radius == 1560, "wrong circle")
            let old = Boundary.active!
            try await verifyBackgroundSuccess(old)
        case "movementWhileLocked":
            app.applicationState = .background
            app.isProtectedDataAvailable = false
            try configured()
            check(Manager.movementStarts == 1, "no movement wake subscription")
            Boundary.active?.fail()
            Manager.move(CLLocation(longitude: 0.001, accuracy: 100))
            check(Manager.requests.isEmpty && NearbyMaps.requests == 0, "inside move triggered work")
            Manager.move(CLLocation(longitude: 0.03, accuracy: 12))
            await until(NearbyMaps.pending[1] != nil)
            check(Manager.requests.isEmpty && app.begins == 1, "precise movement did not start a bounded update")
            Manager.move()
            await resolve()
            check(Fixture.current == 30_000 && model.automatic && !model.deferred, "background map did not replace")
            check(Manager.movementStarts == 1 && Boundary.active?.longitude == 0.03, "replacement duplicated movement subscription")
            check(link.messages.last?.1["op"] as? String == "areaReady" && link.opens == 0,
                  "background map was not announced safely")
        case "movementCoarse":
            try configured()
            app.applicationState = .background
            Manager.move(CLLocation(longitude: 0.03, accuracy: 500))
            check(Manager.requests.count == 1 && NearbyMaps.requests == 0, "coarse movement fetched tiles directly")
            Manager.move()
            Manager.deliver()
            await until(NearbyMaps.pending[1] != nil)
            await resolve()
            check(Fixture.current == 30_000 && Manager.requests.count == 1, "precise fallback did not complete once")
        case "movementOptOut":
            try configured()
            let monitor = Manager.movement!
            model.setAutomatic(false)
            check(Manager.movement == nil && Manager.movementStops == 1, "opt-out left movement subscription")
            monitor.delegate?.locationManager(monitor, didUpdateLocations: [CLLocation()])
            check(Manager.requests.isEmpty && NearbyMaps.requests == 0 && !restarted().automatic,
                  "retired movement callback initiated work")
        case "movementPermission":
            try configured(false)
            check(Manager.movementStarts == 0, "disabled sync started movement monitoring")
            Manager.status = .authorizedWhenInUse
            model.setAutomatic(true)
            check(Manager.movementStarts == 0, "When In Use started movement monitoring")
            Manager.change(.authorizedAlways)
            check(Manager.movementStarts == 1, "Always did not arm movement")
            Manager.change(.authorizedAlways, accuracy: .reducedAccuracy)
            check(Manager.movement == nil, "reduced accuracy failed to stop movement")
        case "autoHandshake":
            try configured(false)
            app.applicationState = .background
            let digest = try RoutePackage(Fixture.map()).digest
            model.handle(packet(digest: digest), link: link)
            check(link.messages.last?.1["auto"] as? Int == 0, "disabled sync advertised as enabled")
            model.setAutomatic(true)
            model.handle(packet(digest: digest), link: link)
            check(link.messages.last?.1["auto"] as? Int == 1, "enabled sync not advertised")
            check(Manager.requests.isEmpty && NearbyMaps.requests == 0, "automatic pull started location work")
            link.identity = Fixture.other
            model.handle(packet(), link: link)
            check(link.messages.last?.1["auto"] == nil && link.messages.last?.1["op"] as? String == "idle",
                  "unbound watch obtained sync preference")
        case "disconnected":
            link.connected = false
            try configured()
            await fetching()
            await resolve()
            check(Fixture.current == 30_000 && link.messages.isEmpty, "offline watch prevented local replacement or received a message")
            link.connected = true
            model.notifyWatch(forcePrimary: true)
            check(link.messages.contains { $0.0 == .wayloom }, "watch was not notified on reconnect")
        case "foregroundVisit":
            Manager.status = .authorizedWhenInUse
            link.connected = false
            try configured(age: 8 * 86_400)
            model.showMap(true)
            check(Manager.requests.count == 1 && Boundary.active == nil, "visible check blocked or monitor active")
            Manager.deliver(CLLocation(longitude: 0))
            await until(NearbyMaps.pending[1] != nil)
            await resolve(Fixture.map())
            check(Date.now.timeIntervalSince(model.date!) < 10 && !model.installed(.wayloom), "stale area not replaced")
            check(app.begins == 0 && Manager.promptCount == 0, "foreground visit asked for permission or background time")
        case "backgroundPoll":
            app.applicationState = .background
            try configured(age: 800_000)
            model.handle(packet(explicit: true), link: link)
            model.handle(packet(peer: .wayrun), link: link)
            check(Manager.requests.isEmpty && Manager.promptCount == 0 && !model.busy, "radio initiated background GPS or download")
            check(link.messages.allSatisfy { $0.1["pin"] == nil }, "background pin sent")
        case "providerError", "invalidData", "storageFailure":
            try configured()
            let original = try Data(contentsOf: Fixture.file)
            await fetching()
            if scenario == "storageFailure" { files.failSave = true }
            await resolve(scenario == "providerError" ? nil : Fixture.map(30_000, invalid: scenario == "invalidData"))
            let after = try Data(contentsOf: Fixture.file)
            check(original == after, "failed replacement changed disk bytes")
            confirmUnchanged()
            check(model.deferred && model.problem == nil && link.messages.isEmpty, "failed background work interrupted the user or notified watch")
        case "revoke", "precision", "refreshRevoked", "turnOff", "remove", "differentWatch":
            try configured()
            let old = Boundary.active!
            await fetching()
            if scenario == "revoke" { Manager.change(.authorizedWhenInUse) }
            if scenario == "precision" { Manager.change(.authorizedAlways, accuracy: .reducedAccuracy) }
            if scenario == "refreshRevoked" { app.backgroundRefreshStatus = .denied }
            if scenario == "turnOff" { model.setAutomatic(false) }
            if scenario == "remove" { model.remove() }
            if scenario == "differentWatch" { link.identity = Fixture.other; model.selectionChanged() }
            await resolve()
            old.exit()
            check(Manager.requests.count == 1 && link.messages.isEmpty, "old callback requested GPS or sent a message")
            if scenario == "remove" { check(model.map == nil && Fixture.current == nil, "removed map came back") }
            else { check(Fixture.current == 0, "revoked refresh committed") }
            if scenario == "differentWatch" || scenario == "turnOff" || scenario == "remove" {
                check(!model.automatic && !restarted().automatic && Boundary.active == nil, "sync reactivated")
            }
        case "expired":
            try configured()
            await fetching()
            app.outstanding.values.first?()
            await until(model.deferred && app.outstanding.isEmpty)
            await resolve()
            confirmUnchanged()
            check(app.ended.count == 1 && model.problem == nil, "late replacement after expiration")
        case "noBackgroundTime":
            app.denyTime = true
            app.applicationState = .background
            try configured()
            Boundary.active?.exit()
            check(model.deferred && Manager.requests.isEmpty && app.outstanding.isEmpty, "denied background time was ignored")
        case "uncertain", "inside", "cooldown", "noFix":
            try configured(age: scenario == "cooldown" ? 10 : 3600)
            beginExit()
            switch scenario {
            case "uncertain": Manager.deliver(CLLocation(accuracy: 251))
            case "inside": Manager.deliver(CLLocation(longitude: 0.002))
            case "noFix": Manager.deliver(nil)
            default: Manager.deliver()
            }
            check(!model.busy && app.outstanding.isEmpty, "ineligible fix triggered a download or leaked time")
            check(model.deferred == (scenario != "inside"), "incorrect defer state")
            confirmUnchanged()
        case "lockedRestore":
            files.locked = true
            app.isProtectedDataAvailable = false
            app.applicationState = .background
            try configured()
            model.resume()
            check(model.map == nil && model.problem == nil && Boundary.active == nil, "unavailable data assumed accessible")
            files.locked = false
            await postUnlock()
            await until(Boundary.watches == 1)
            check(model.automatic && Manager.promptCount == 0, "unlock failed to restore consent safely")
        case "alreadyUnlockedOnce":
            app.isProtectedDataAvailable = false
            app.applicationState = .background
            try configured()
            check(model.automatic && Boundary.watches == 1, "readable opted-in area not passed to protected monitor")
            check(Manager.requests.isEmpty && Manager.promptCount == 0, "locked launch requested location")
        case "missingWatch":
            link.identity = nil
            try configured()
            model.resume()
            check(!model.automatic && Boundary.active == nil && Manager.requests.isEmpty, "no selected watch")
        case "corrupt":
            try Fixture.store(true)
            try Data([1, 2]).write(to: Fixture.file)
            model.configure(link)
            check(!model.automatic && model.map == nil && model.problem != nil && Boundary.watches == 0, "corrupt data trusted")
        case "enableDiskFailure":
            try configured(false)
            files.failSave = true
            model.setAutomatic(true)
            files.failSave = false
            check(!model.automatic && !restarted().automatic && Boundary.active == nil && Manager.promptCount == 0, "failed opt-in armed location")
        case "optOutDiskFailure":
            try configured()
            files.failSave = true
            model.setAutomatic(false)
            check(!model.automatic && Boundary.active == nil, "opt-out did not take effect immediately")
            files.failSave = false
            let next = restarted()
            check(!next.automatic && Boundary.active == nil, "failed save resurrected automatic sync on relaunch")
        case "whenInUseHidden":
            Manager.status = .authorizedWhenInUse
            try configured()
            model.showMap(true)
            Manager.deliver()
            await until(NearbyMaps.pending[1] != nil)
            link.messages.removeAll()
            app.applicationState = .background
            model.showMap(false)
            await resolve()
            check(Fixture.current == 0 && link.messages.isEmpty, "When In Use download committed after backgrounding")
        case "whenInUseInactiveCommit":
            Manager.status = .authorizedWhenInUse
            try configured()
            model.showMap(true)
            Manager.deliver()
            await until(NearbyMaps.pending[1] != nil)
            link.messages.removeAll()
            app.applicationState = .background
            await resolve()
            check(Fixture.current == 0 && link.messages.isEmpty, "commit raced the scene callback")
        case "staleExpiration":
            try configured()
            beginExit()
            let expirePrior = app.outstanding.values.first!
            expirePrior()
            Manager.deliver(CLLocation(longitude: 0))
            Boundary.active?.exit()
            check(app.begins == 2 && app.outstanding.count == 1, "second exit not started")
            await Task { @MainActor in }.value
            check(app.outstanding.count == 1 && !model.deferred, "expired task canceled a subsequent request")
            Manager.deliver(nil)
            check(app.outstanding.isEmpty, "second task not released")
        case "keyMissing", "keyMismatch", "keyUnavailable":
            try Fixture.store(true)
            if scenario == "keyMissing" { keys.values[.areaSync] = nil }
            if scenario == "keyMismatch" { keys.values[.areaSync] = Fixture.other }
            if scenario == "keyUnavailable" { keys.failRead = true }
            model.configure(link)
            check(!model.automatic && Boundary.active == nil, "map flag trusted without matching consent")
        case "keySaveFailure":
            try configured(false)
            keys.failSave = true
            model.setAutomatic(true)
            keys.failSave = false
            check(!model.automatic && !restarted().automatic && Boundary.active == nil, "receipt failure still enabled monitoring")
        case "keyDeleteFailure":
            try configured()
            keys.failDelete = true
            model.setAutomatic(false)
            keys.failDelete = false
            check(!model.automatic && !restarted().automatic && Boundary.active == nil, "failed receipt deletion defeated clean map opt-out")
        case "newMap":
            Manager.status = .notDetermined
            model.configure(link)
            model.useMyArea()
            check(Manager.foregroundPrompts == 1 && Manager.alwaysPrompts == 0, "manual flow requested Always")
            Manager.change(.authorizedWhenInUse)
            check(Manager.requests.count == 1, "manual flow did not request one fix")
            Manager.deliver()
            await until(NearbyMaps.pending[1] != nil)
            await resolve()
            check(!model.automatic && !model.workoutSync && Boundary.active == nil &&
                  keys.values[.areaSync] == nil && keys.values[.workoutSync] == nil,
                  "new map silently opted in")
            check(link.messages.map(\.0) == [.wayloom], "new map hinted an unselected field")
            check(files.protections.last == .complete, "default protection not restored")
            model.stopTransfers()
        case "protection":
            try configured(false)
            model.setAutomatic(true)
            check(files.protections.last == .completeUntilFirstUserAuthentication && keys.values[.areaSync] == link.identity,
                  "opt-in did not bind receipt and set background-readable protection")
            model.setAutomatic(false)
            check(files.protections.last == .complete && keys.values[.areaSync] == nil,
                  "opt-out left receipt or background-readable protection")
        case "boundDifferent":
            link.identity = Fixture.other
            try configured()
            check(!model.authorized && Boundary.active == nil, "wrong watch authorized")
            model.send()
            check(!model.automatic && model.authorized && !model.installed(.wayloom), "new watch inherited automatic sync or installation")
            model.stopTransfers()
            let next = restarted()
            check(!next.automatic && Boundary.active == nil, "different watch armed monitor")
        case "oldReceipt":
            try Fixture.store(false)
            keys.values[.areaSync] = Fixture.identity
            model.configure(link)
            check(!model.automatic && Boundary.active == nil, "orphaned receipt became consent")
        case "keyLocked":
            app.isProtectedDataAvailable = false
            app.applicationState = .background
            keys.failRead = true
            try configured()
            check(!model.automatic && Boundary.active == nil, "unreadable receipt used")
            keys.failRead = false
            await postUnlock()
            await until(Boundary.watches == 1)
            check(model.automatic && model.problem == nil, "temporarily unreadable Keychain receipt not retried on unlock")
        case "duringEstimate":
            Manager.status = .authorizedWhenInUse
            try configured(false, age: 800_000)
            model.showMap(true)
            check(Manager.requests.count == 1, "starting estimate was not pending")
            model.setAutomatic(true)
            Manager.deliver()
            check(model.busy, "enabling during a location estimate skipped the active visit")
            await until(NearbyMaps.pending[1] != nil)
            await resolve()
            check(Fixture.current == 30_000, "promoted estimate did not update map")
        case "transferSuccess", "transferFailure":
            try configured()
            let current = try RoutePackage(Fixture.map())
            let other = try RoutePackage(Fixture.map(30_000))
            check(current.digest != other.digest, "test areas not distinct")
            await fetching()
            model.handle(packet(), link: link)
            let previousID = model.jobs[.wayloom]?.id
            check(previousID != nil && link.messages.last?.1["hash"] as? String == current.digest,
                  "watch could not fetch the old package during refresh")
            if scenario == "transferFailure" {
                await resolve(nil)
                check(model.jobs[.wayloom]?.id == previousID && Fixture.current == 0, "failed refresh disrupted existing transfer")
            } else {
                await resolve()
                check(model.jobs.isEmpty && Fixture.current == 30_000, "new transfer and old package overlapped")
                model.handle(packet(digest: current.digest), link: link)
                check(link.messages.last?.1["hash"] as? String == other.digest, "replacement offer returned wrong digest")
                model.handle(packet(digest: other.digest), link: link)
                check(model.installed(.wayloom) && link.messages.last?.1["op"] as? String == "current",
                      "matching watch digest not acknowledged")
                let record = try Fixture.load()
                check(record.automatic == true && record.installed.contains(Peer.wayloom.rawValue),
                      "watch acknowledgment dropped auto preference")
            }
            model.stopTransfers()
        case "expiredFix", "revokedFix", "offDuringFix", "forgetDuringFix":
            try configured()
            beginExit()
            if scenario == "expiredFix" {
                app.outstanding.values.first?()
                await until(app.outstanding.isEmpty)
            }
            if scenario == "revokedFix" { Manager.change(.authorizedWhenInUse) }
            if scenario == "offDuringFix" { model.setAutomatic(false) }
            if scenario == "forgetDuringFix" { link.identity = nil; model.forgetRecipient() }
            Manager.deliver()
            check(NearbyMaps.requests == 0 && app.outstanding.isEmpty && !model.busy,
                  "late fix initiated a request or leaked background time")
            check(Fixture.current == 0, "late fix replaced map")
        case "outOfOrder":
            try configured()
            await fetching()
            model.cancel()
            app.applicationState = .active
            model.useMyArea()
            Manager.deliver(CLLocation(longitude: 0.05))
            await until(NearbyMaps.pending[2] != nil)
            await resolve(Fixture.map(50_000), id: 2)
            check(Fixture.current == 50_000, "new manual request did not win")
            await resolve(Fixture.map(30_000), count: 2)
            check(Fixture.current == 50_000 && model.map?.origin.lonE6 == 50_000 && Boundary.active?.longitude == 0.05,
                  "late canceled completion replaced a newer map")
            model.stopTransfers()
        case "failMonitor":
            try configured()
            let old = Boundary.active!
            old.fail()
            check(model.coverage == .failed, "monitor failure invisible")
            old.exit()
            check(Manager.requests.isEmpty, "retired boundary requested location after failure")
            model.resume()
            check(Boundary.watches == 2 && model.coverage == .background, "monitor not retried on resume")
        case "lateReceipt":
            link.identity = nil
            try configured()
            check(Boundary.active == nil, "missing watch allowed launch")
            link.identity = Fixture.identity
            model.selectionChanged()
            check(model.automatic && Boundary.watches == 1, "matching identity arrived after launch but never armed")
        case "doubleFailure":
            try configured()
            keys.failDelete = true
            files.failSave = true
            model.setAutomatic(false)
            check(!model.automatic && Boundary.active == nil && model.problem != nil && model.needsSettings,
                  "dual revocation failure did not surface a warning")
        case "keyNilLocked", "keyMismatchLocked":
            app.isProtectedDataAvailable = false
            app.applicationState = .background
            try Fixture.store(true)
            keys.values[.areaSync] = scenario == "keyNilLocked" ? nil : Fixture.other
            model.configure(link)
            check(!model.automatic && Boundary.active == nil && model.problem == nil, "nil or mismatched receipt permitted startup")
            await postUnlock()
            check(!model.automatic && Manager.promptCount == 0 && Boundary.active == nil, "unlock invented consent")
        case "keyErrorPersists":
            app.isProtectedDataAvailable = false
            keys.failRead = true
            try configured()
            await postUnlock()
            check(model.map != nil && !model.automatic && Boundary.active == nil, "persistent receipt error hid the map or authorized monitoring")
        case "protectedMissing":
            app.isProtectedDataAvailable = false
            model.configure(link)
            await postUnlock()
            check(model.map == nil && model.problem == nil && !model.automatic && Manager.promptCount == 0, "missing map appeared as a lock error")
        case "preferenceAlert":
            Manager.status = .denied
            try configured(false)
            model.useMyArea()
            check(model.needsSettings && !model.retryDownload, "permission denial lacks settings recovery")
            Manager.change(.authorizedWhenInUse)
            files.failSave = true
            model.setAutomatic(true)
            check(model.problem != nil && !model.needsSettings && !model.retryDownload, "preference failure offered an unrelated retry")
            check(Manager.promptCount == 0 && Manager.requests.isEmpty, "failed consent requested location")
        case "manualRetry":
            model.configure(link)
            model.useMyArea()
            Manager.deliver()
            await until(NearbyMaps.pending[1] != nil)
            await resolve(nil)
            check(model.problem != nil && model.retryDownload && !model.needsSettings, "manual network error lacks retry")
        default: try await workout()
        }
        print("PASS", scenario)
    }

    static func verifyBackgroundSuccess(_ old: Boundary.Entry) async throws {
        beginExit()
        old.exit()
        check(Manager.requests.count == 1 && app.begins == 1, "duplicate exit started another operation")
        Manager.deliver()
        await until(NearbyMaps.pending[1] != nil)
        confirmUnchanged()
        check(model.step == .loading(3), "progress not reported")
        await resolve()
        let record = try Fixture.load()
        check(record.area.origin.lonE6 == 30_000 && record.automatic == true && record.installed.isEmpty, "replacement metadata incorrect")
        check(model.automatic && Boundary.active?.longitude == 0.03 && !model.deferred, "new map did not rearm")
        check(link.opens == 0 && link.messages.count == 1 && link.messages.allSatisfy {
            $0.0 == .wayloom && $0.1["op"] as? String == "areaReady" && $0.1["pin"] == nil
        }, "background sent a pin, launched the app or hinted an unselected field")
        old.exit()
        check(Manager.requests.count == 1, "retired boundary remained live")
    }
}
