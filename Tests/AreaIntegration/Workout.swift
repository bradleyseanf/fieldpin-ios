import Foundation

extension Tests {
    static func workoutPacket(_ op: String, session: Int = 0, index: Int? = nil, age: Int = 0) -> Packet {
        var fields: [AnyHashable: Any] = ["v": 1, "op": op, "id": 2, "sid": session, "t": Packet.now - age]
        if let index { fields["i"] = index }
        return Packet(fields, from: .wayrun)!
    }

    static func workoutReply(_ request: Packet, _ expected: String, line: UInt = #line) {
        let count = link.messages.count
        model.handle(request, link: link)
        check(link.messages.count == count + 1 && link.messages.last?.0 == .wayrun &&
              link.messages.last?.1["op"] as? String == expected, "wrong field response", line: line)
        check(link.messages.last?.1["pin"] == nil, "field received a location estimate", line: line)
        if expected == "idle" {
            check(link.messages.last?.1.count == 5, "idle packet leaked area information", line: line)
        }
    }

    static func workoutHint(line: UInt = #line) {
        check(link.messages.count == 1 && link.messages.first?.0 == .wayrun &&
              link.messages.first?.1["op"] as? String == "areaReady" &&
              link.messages.first?.1.count == 3 && link.opens == 0,
              "expected a single transient field hint", line: line)
    }

    static func noLocationWork(line: UInt = #line) {
        check(!model.busy && Manager.requests.isEmpty && Manager.promptCount == 0 &&
              NearbyMaps.requests == 0 && app.begins == 0, "field preference initiated location work", line: line)
    }

    static func workout() async throws {
        let request = packet(peer: .wayrun)
        switch scenario {
        case "workoutDefault":
            try configured()
            check(model.automatic && !model.workoutSync, "automatic sync activated the field")
            model.notifyWorkout()
            model.notifyWatch()
            check(link.messages.isEmpty, "unselected field notified")
            workoutReply(request, "idle")
            model.handle(packet(), link: link)
            check(model.jobs[.wayloom] != nil && model.jobs[.wayrun] == nil, "standalone app blocked")
            noLocationWork()
        case "workoutOn":
            Manager.status = .notDetermined
            try configured(false)
            model.setWorkoutSync(true)
            model.setWorkoutSync(true)
            workoutHint()
            check(model.workoutSync && !model.automatic && !model.installed(.wayrun), "hint became an acknowledgment")
            let record = try Fixture.load()
            check(record.workout == true && !record.installed.contains(Peer.wayrun.rawValue) &&
                  files.protections.last == .complete, "Workout weakened protection or fabricated receipt")
            check(restarted().workoutSync && Boundary.watches == 0 && keys.values[.areaSync] == nil,
                  "preference was lost or shared with automatic sync")
            link.messages.removeAll()
            model.notifyWorkout()
            workoutHint()
            noLocationWork()
        case "workoutOnly":
            link.installed = [Peer.wayloom.id: false, Peer.wayrun.id: true]
            try configured(false)
            model.notifyWatch(open: true)
            check(link.messages.isEmpty, "install alone must not opt in to street sharing")
            model.setWorkoutSync(true)
            workoutHint()
            link.messages.removeAll()
            model.send()
            workoutHint()
            try await Task.sleep(for: .seconds(1.7))
            check(link.opens == 0, "workout-only sync tried to launch Wayloom")
            model.handle(request, link: link)
            check(model.jobs[.wayrun] != nil && model.jobs[.wayloom] == nil, "field cannot sync independently")
            noLocationWork()
        case "workoutEarly":
            model.configure(link)
            model.setWorkoutSync(true)
            check(restarted().workoutSync && model.map == nil && link.messages.isEmpty, "early consent lost")
            noLocationWork()
            workoutReply(request, "idle")
            link.messages.removeAll()
            model.useMyArea()
            Manager.deliver()
            await until(NearbyMaps.pending[1] != nil)
            await resolve()
            check(Set(link.messages.map(\.0)) == [.wayloom, .wayrun] && model.workoutSync && !model.automatic,
                  "first saved area omitted opted-in field")
            check(restarted().workoutSync && !model.installed(.wayrun), "new map assumed installed")
        case "workoutUnshared":
            try Fixture.store(false, recipient: nil)
            model.configure(link)
            let before = try Data(contentsOf: Fixture.file)
            model.setWorkoutSync(true)
            model.notifyWorkout()
            let after = try Data(contentsOf: Fixture.file)
            check(before == after && !model.authorized && restarted().workoutSync && link.messages.isEmpty,
                  "toggle authorized an unshared map")
            workoutReply(request, "idle")
            model.send()
            check(model.authorized && model.workoutSync && restarted().workoutSync, "explicit send lost opt-in")
            workoutReply(request, "offer")
            noLocationWork()
        case "workoutPeer":
            try configured(true)
            model.setWorkoutSync(true)
            let first = Boundary.active
            model.setAutomatic(false)
            check(model.workoutSync && !model.automatic && first != nil && Boundary.active == nil,
                  "automatic toggle changed field permission")
            model.setAutomatic(true)
            let watches = Boundary.watches
            model.setWorkoutSync(false)
            check(!model.workoutSync && model.automatic && Boundary.active != nil && Boundary.watches == watches,
                  "field toggle changed automatic sync")
            check(keys.values[.areaSync] == Fixture.identity && keys.values[.workoutSync] == nil,
                  "consent slots mixed")
            noLocationWork()
        case "workoutReceipt", "workoutCancel":
            try configured(false)
            model.setWorkoutSync(true)
            model.handle(packet(), link: link)
            let primary = model.jobs[.wayloom]?.id
            workoutReply(request, "offer")
            let session = model.jobs[.wayrun]!.id
            let count = model.jobs[.wayrun]!.count
            let messages = link.messages.count
            model.notifyWorkout()
            check(link.messages.count == messages, "duplicate hint interrupted transfer")
            workoutReply(workoutPacket("astored", session: session), "idle")
            check(!model.installed(.wayrun), "premature receipt trusted")
            for i in 0..<count {
                workoutReply(workoutPacket("apart", session: session, index: i), "part")
            }
            check(!model.installed(.wayrun), "last chunk mistaken for saved map")
            let receipt = workoutPacket("astored", session: session)
            if scenario == "workoutCancel" {
                model.setWorkoutSync(false)
                check(model.jobs[.wayrun] == nil && !restarted().workoutSync, "field job survived withdrawal")
                workoutReply(receipt, "idle")
                workoutReply(workoutPacket("apart", session: session, index: 0), "idle")
                model.setWorkoutSync(true)
                workoutReply(receipt, "idle")
                check(!model.installed(.wayrun), "withdrawn job restored a receipt")
            } else {
                workoutReply(receipt, "stored")
                check(model.installed(.wayrun) && restarted().installed(.wayrun), "receipt lost")
                model.setWorkoutSync(false)
                model.setWorkoutSync(true)
                check(!model.installed(.wayrun), "prior receipt reused after opt-out")
                let digest = try RoutePackage(Fixture.map()).digest
                workoutReply(packet(peer: .wayrun, digest: digest), "current")
                check(restarted().installed(.wayrun), "verified watch digest ignored")
            }
            check(primary != nil && model.jobs[.wayloom]?.id == primary, "field change interrupted Wayloom")
        case "workoutStale":
            try configured(false)
            model.setWorkoutSync(true)
            workoutReply(workoutPacket("area", age: 40), "idle")
            let other = try RoutePackage(Fixture.map(30_000)).digest
            workoutReply(packet(peer: .wayrun, digest: other), "offer")
            check(!model.installed(.wayrun), "wrong digest accepted")
            let session = model.jobs[.wayrun]!.id
            model.stopTransfers()
            workoutReply(workoutPacket("astored", session: session), "idle")
            check(!model.installed(.wayrun), "late receipt trusted after disconnect")
        case "workoutReplace", "workoutForgetBeforeArea":
            if scenario == "workoutReplace" { try configured() }
            else { model.configure(link) }
            model.setWorkoutSync(true)
            if scenario == "workoutReplace" {
                workoutReply(request, "offer")
                link.identity = Fixture.other
                check(!model.workoutSync, "replacement inherited preference before selection callback")
                workoutReply(request, "idle")
                model.selectionChanged()
            } else {
                link.identity = nil
                model.forgetRecipient()
                link.identity = Fixture.identity
                model.selectionChanged()
            }
            check(!model.workoutSync && !restarted().workoutSync && model.jobs.isEmpty &&
                  keys.values[.workoutSync] == nil, "old watch consent retained")
            link.messages.removeAll()
            model.setWorkoutSync(true)
            check(link.messages.isEmpty && !model.authorized, "toggle shared prior watch map")
            workoutReply(request, "idle")
            noLocationWork()
        case "workoutLegacy":
            try Fixture.store(false, fieldInstalled: true)
            model.configure(link)
            check(model.workoutSync && model.installed(.wayrun) && restarted().workoutSync &&
                  link.messages.isEmpty, "existing field installation lost or nudged on restore")
            keys.values[.workoutSync] = nil
            check(!restarted().workoutSync, "modern receipt migrated a second time")
            noLocationWork()
        case "workoutOldWatch":
            try Fixture.store(false, recipient: Fixture.other, fieldInstalled: true)
            keys.values[.workoutSync] = Fixture.other
            model.configure(link)
            check(!model.workoutSync && !model.installed(.wayrun), "old installation granted access")
            model.setWorkoutSync(true)
            check(!model.authorized && restarted().workoutSync && link.messages.isEmpty, "unshared area rebound")
            workoutReply(request, "idle")
            model.send()
            check(!model.installed(.wayrun), "send inherited the old watch’s receipt")
            workoutReply(request, "offer")
        case "workoutLocked", "workoutKeyRead":
            try Fixture.store(false, fieldInstalled: true)
            app.isProtectedDataAvailable = false
            files.locked = scenario == "workoutLocked"
            keys.failRead = scenario == "workoutKeyRead"
            model.configure(link)
            check(!model.workoutSync, "unavailable storage treated as permission")
            workoutReply(request, "idle")
            files.locked = false
            keys.failRead = false
            await postUnlock()
            await until(model.workoutSync)
            check(model.installed(.wayrun), "unlock lost the existing field receipt")
            noLocationWork()
        case "workoutKeySave", "workoutDisk":
            try configured(false)
            keys.failSave = scenario == "workoutKeySave"
            files.failSave = scenario == "workoutDisk"
            model.setWorkoutSync(true)
            keys.failSave = false
            files.failSave = false
            check(model.problem != nil && !model.workoutSync && !restarted().workoutSync &&
                  link.messages.isEmpty && !model.retryDownload && !model.needsSettings, "failed grant sent data")
            workoutReply(request, "idle")
            noLocationWork()
        case "workoutDisableDisk", "workoutDisableKey", "workoutDisableBoth":
            try Fixture.store(false, fieldInstalled: true)
            model.configure(link)
            files.failSave = scenario == "workoutDisableDisk"
            keys.failDelete = scenario != "workoutDisableDisk"
            keys.failSave = scenario == "workoutDisableBoth"
            model.setWorkoutSync(false)
            check(!model.workoutSync && !model.installed(.wayrun), "revocation not immediate")
            workoutReply(request, "idle")
            if scenario == "workoutDisableBoth" {
                check(model.problem != nil, "failure to persist preference not reported")
            }
            keys.failDelete = false
            keys.failSave = false
            files.failSave = false
            check(!restarted().workoutSync, "revoked permission returned after relaunch")
            model.resume()
            check(keys.values[.workoutSync] != Fixture.identity, "revocation retry kept the watch identity")
        case "workoutOffline":
            link.connected = false
            try configured(false)
            model.setWorkoutSync(true)
            check(model.workoutSync && link.messages.isEmpty, "offline hint sent")
            link.connected = true
            model.notifyWatch()
            workoutHint()
            check(!model.installed(.wayrun), "reconnect marked field as installed")
        case "workoutRevokeRetry":
            try configured(false)
            model.setWorkoutSync(true)
            workoutReply(request, "offer")
            files.failSave = true
            keys.failDelete = true
            keys.failSave = true
            model.setWorkoutSync(false)
            model.resume()
            check(!model.workoutSync && model.jobs.isEmpty && model.problem != nil,
                  "unsaved revocation silent or transfer still active")
            workoutReply(request, "idle")
            files.failSave = false
            keys.failDelete = false
            keys.failSave = false
            model.resume()
            check(!restarted().workoutSync, "resume failed to save earlier opt-out")
        case "workoutReplaceWithoutMap":
            model.configure(link)
            model.setWorkoutSync(true)
            link.identity = Fixture.other
            model.selectionChanged()
            check(!model.workoutSync && keys.values[.workoutSync] == nil, "unbound consent survived replacement")
            link.identity = Fixture.identity
            model.selectionChanged()
            check(!model.workoutSync && !restarted().workoutSync, "old preference silently reactivated")
            noLocationWork()
        case "workoutRefresh":
            try configured()
            model.setWorkoutSync(true)
            let old = try RoutePackage(Fixture.map()).digest
            workoutReply(packet(peer: .wayrun, digest: old), "current")
            link.messages.removeAll()
            await fetching()
            await resolve()
            check(model.workoutSync && !model.installed(.wayrun) && restarted().workoutSync &&
                  Set(link.messages.map(\.0)) == [.wayloom, .wayrun] && link.opens == 0,
                  "replacement lost consent or inherited a stale receipt")
            workoutReply(packet(peer: .wayrun, digest: old), "offer")
        case "workoutManualRemove":
            try configured(false)
            model.setWorkoutSync(true)
            workoutReply(request, "offer")
            model.remove()
            check(model.map == nil && model.jobs.isEmpty && restarted().workoutSync,
                  "removing map changed field preference or retained a job")
            workoutReply(request, "idle")
        case "workoutNoWatch":
            link.identity = nil
            try configured(false)
            model.setWorkoutSync(true)
            check(!model.workoutSync && keys.values[.workoutSync] == nil && link.messages.isEmpty,
                  "unpaired grant accepted")
            noLocationWork()
        case "workoutLockedForget":
            app.isProtectedDataAvailable = false
            files.locked = true
            try Fixture.store(false, fieldInstalled: true)
            model.configure(link)
            link.identity = nil
            model.forgetRecipient()
            files.locked = false
            await postUnlock()
            link.identity = Fixture.identity
            model.selectionChanged()
            check(!model.workoutSync && !restarted().workoutSync, "locked forget re-imported old consent")
        default: fatalError("Unknown scenario")
        }
        model.stopTransfers()
    }
}
