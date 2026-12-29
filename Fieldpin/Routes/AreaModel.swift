import Combine
import CoreLocation
import FieldpinKit
import SwiftUI

// This file is the only persistent nearby map on the phone. It contains no
// raw GPS fix, activity, route, username, device name or provider response.
private struct SavedArea: Codable {
    let area: NearbyArea
    let date: Date
    var recipient: Data?
    var installed: Set<String> = []
    // Existing files have no opt-in, even if iOS already allows location.
    var automatic: Bool?
    // Only maps written before the separate Workout switch lack this flag.
    var workout: Bool?

    private static var directory: URL {
        URL.applicationSupportDirectory.appending(component: "Nearby", directoryHint: .isDirectory)
    }
    private static var file: URL { directory.appending(component: "area.json") }

    static func read() throws -> SavedArea? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let attributes = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
              let size = attributes.fileSize, (1...400_000).contains(size) else { throw AreaError.invalid }
        let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
        _ = try value.area.encodedWithNames()
        return value
    }

    func write() throws {
        var folder = Self.directory
        _ = try area.encodedWithNames()
        let optedIn = automatic == true && recipient != nil
        let protection: FileProtectionType = optedIn ? .completeUntilFirstUserAuthentication : .complete
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: protection])
        try FileManager.default.setAttributes([.protectionKey: protection], ofItemAtPath: folder.path)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        let data = try JSONEncoder().encode(self)
        guard data.count <= 400_000 else { throw AreaError.storage }
        try data.write(to: Self.file, options: [.atomic, optedIn ?
            .completeFileProtectionUntilFirstUserAuthentication : .completeFileProtection])
    }

    static func remove() throws {
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }
}

@MainActor
final class AreaModel: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    enum Step: Equatable { case idle, locating, loading(Int) }
    @Published private(set) var step: Step = .idle
    @Published private var saved: SavedArea?
    @Published private(set) var jobs: [Peer: RouteOffer] = [:]
    @Published var problem: String?
    @Published private(set) var needsSettings = false
    let showMaps = PassthroughSubject<Void, Never>()
    private var visit = MapVisit()
    private var assist: CLLocationManager?
    private var assistTimeout: Task<Void, Never>?
    private var marker: MapStart?
    private var markerExpiry: Task<Void, Never>?
    private weak var link: WatchLink?
    private var locator: CLLocationManager?
    private var download: Task<Void, Never>?
    private var openTask: Task<Void, Never>?
    private var expiry: [Peer: Task<Void, Never>] = [:]
    private var generation = UUID()
    private var requestedLocation = false
    private var waitingForUnlock = false
    private var unlock: AnyCancellable?
    @Published private(set) var retryDownload = false
    private var access: CLLocationManager?
    private var movementMonitoring = false
    private var checkedMovementCleanup = false
    private var lastMovementCheck: Date?
    private let boundary = AreaBoundary()
    private var watched: AreaRefresh?
    private var automaticFetch: AreaRefresh.Trigger?
    private var checking: AreaRefresh.Trigger?
    private var time: UIBackgroundTaskIdentifier = .invalid
    private var timeGeneration = UUID()
    enum Coverage { case disabled, permission, foreground, background, failed }
    @Published private(set) var coverage: Coverage = .disabled
    @Published private(set) var deferred = false
    var automatic: Bool { saved?.automatic == true && authorized }

    // The selected watch can opt in before any map exists. Its consent
    // never grants permission to share an area saved for another watch.
    @Published private var workoutRecipient: Data?
    private var retryWorkoutRead = false
    private var retryWorkoutRevocation = false
    var workoutSync: Bool {
        guard let identity = link?.identity else { return false }
        return workoutRecipient == identity
    }

    var map: NearbyArea? { saved?.area }
    var date: Date? { saved?.date }
    var busy: Bool { step != .idle }
    var authorized: Bool {
        guard let identity = link?.identity else { return false }
        return saved?.recipient == identity
    }

    func installed(_ peer: Peer) -> Bool {
        authorized && (peer != .wayrun || workoutSync) && saved?.installed.contains(peer.rawValue) == true
    }

    func configure(_ link: WatchLink) {
        self.link = link
        unlock = NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)
            .sink { [weak self] _ in
                Task { @MainActor in self?.resume() }
            }
        restore()
    }

    private func restore() {
        do {
            var item = try SavedArea.read()
            // Require both the saved preference and an independent,
            // device-bound receipt. A failed rewrite after opt-out cannot
            // re-enable monitoring on the next launch.
            if item?.automatic == true {
                do {
                    let consent = try PrivateStore.load(.areaSync)
                    if consent == nil || consent != item?.recipient { item?.automatic = false }
                } catch {
                    item?.automatic = false
                    if !UIApplication.shared.isProtectedDataAvailable {
                        waitingForUnlock = true
                        return
                    }
                }
            }
            saved = item
            waitingForUnlock = saved == nil && !UIApplication.shared.isProtectedDataAvailable
        } catch {
            waitingForUnlock = !UIApplication.shared.isProtectedDataAvailable
            if !waitingForUnlock { problem = "Couldn’t open the saved area. Download it again." }
        }
        if !waitingForUnlock {
            restoreWorkout()
            synchronizeBoundary()
        }
    }

    func resume() {
        if retryWorkoutRevocation { revokeWorkout() }
        if waitingForUnlock && UIApplication.shared.isProtectedDataAvailable {
            restore()
            notifyWatch(forcePrimary: true)
        } else if !waitingForUnlock {
            if retryWorkoutRead && UIApplication.shared.isProtectedDataAvailable {
                restoreWorkout()
                notifyWorkout()
            }
            synchronizeBoundary()
        }
    }

    func selectionChanged() {
        if let item = saved, item.recipient != nil, !authorized { forgetRecipient() }
        else if !waitingForUnlock {
            restoreWorkout()
            synchronizeBoundary()
        }
    }

    func showMap(_ visible: Bool) {
        let entering = !visit.visible && visible
        visit.show(visible)
        if visible {
            if entering { notifyWatch(forcePrimary: true) }
            refreshStart()
        } else {
            if automaticFetch == .visit { cancel() }
            if checking != .exit { stopAssist() }
            setMarker(nil)
        }
    }

    private func refreshStart(explicit: Bool = false) {
        guard visit.visible, assist == nil, authorized, !busy, link?.connected == true || automatic,
              UIApplication.shared.applicationState == .active else { return }
        // A watch request alone can never start a background location check.
        let manager = CLLocationManager()
        let allowed = manager.authorizationStatus == .authorizedWhenInUse ||
            manager.authorizationStatus == .authorizedAlways
        guard visit.begin(eligible: allowed, alreadyFresh: marker?.packet() != nil, explicit: explicit)
        else { return }
        requestFix(manager, trigger: automatic ? .visit : nil)
    }

    private func requestFix(_ manager: CLLocationManager, trigger: AreaRefresh.Trigger?) {
        checking = trigger
        assist = manager
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.delegate = self
        manager.requestLocation()
        assistTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled { self?.finishAssist(nil) }
        }
    }

    private func stopAssist() {
        assistTimeout?.cancel()
        assistTimeout = nil
        assist?.delegate = nil
        assist?.stopUpdatingLocation()
        assist = nil
        checking = nil
    }

    private func finishAssist(_ location: CLLocation?) {
        let trigger = checking
        stopAssist()
        defer { if automaticFetch == nil { endTime() } }
        guard let area = map, authorized, !busy, let link else { return }
        let visible = visit.visible && UIApplication.shared.applicationState == .active
        guard let location else {
            if trigger != nil && automatic { deferred = true }
            return
        }
        if let trigger, let date, automatic, trigger == .exit || visible {
            let decision = AreaRefresh(area).decision(
                trigger: trigger, enabled: automatic, selected: authorized, precise: precise,
                backgroundAllowed: backgroundAllowed, latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude, accuracy: location.horizontalAccuracy,
                timestamp: location.timestamp, saved: date)
            deferred = decision == .retryOnVisit
            if decision == .refresh {
                fetch(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                      accuracy: location.horizontalAccuracy, stamp: Int(location.timestamp.timeIntervalSince1970),
                      trigger: trigger)
                return
            }
        }
        guard visible, link.connected,
              let hint = MapStart(map: area, latitude: location.coordinate.latitude,
                                  longitude: location.coordinate.longitude, accuracy: location.horizontalAccuracy,
                                  stamp: Int(location.timestamp.timeIntervalSince1970)) else { return }
        setMarker(hint)
        if link.installed[Peer.wayloom.id] != false && jobs[.wayloom] == nil {
            link.send(["op": "areaReady", "v": 1, "t": Packet.now], to: .wayloom, transient: true)
        }
    }

    func useMyArea() {
        guard !busy else { return }
        retryDownload = false
        stopAssist()
        endTime()
        problem = nil
        needsSettings = false
        requestedLocation = false
        step = .locating
        let manager = CLLocationManager()
        locator = manager
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.delegate = self
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else {
            locationManagerDidChangeAuthorization(manager)
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager === access {
            synchronizeBoundary()
            return
        }
        if manager === assist {
            if manager.authorizationStatus != .authorizedAlways && manager.authorizationStatus != .authorizedWhenInUse {
                stopAssist()
                endTime()
                setMarker(nil)
            }
            return
        }
        guard manager === locator, step == .locating else { return }
        switch manager.authorizationStatus {
        case .denied, .restricted:
            needsSettings = true
            fail("Allow location access to download your area.")
        case .authorizedAlways, .authorizedWhenInUse:
            if !requestedLocation {
                requestedLocation = true
                manager.requestLocation()
            }
        default: break
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if manager === access { return } // Keep the low-power wake source armed.
        if manager === assist { finishAssist(nil); return }
        guard manager === locator else { return }
        fail("Can’t find your area. Move near a window or outside and try again.")
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if manager === access {
            if let location = locations.last { movement(location) }
            return
        }
        if manager === assist { finishAssist(locations.last); return }
        guard manager === locator, step == .locating else { return }
        guard let fix = locations.last, fix.horizontalAccuracy >= 0,
              abs(fix.timestamp.timeIntervalSinceNow) <= 120 else {
            fail("No recent location. Try again outside.")
            return
        }
        guard fix.horizontalAccuracy <= 950 else {
            needsSettings = manager.accuracyAuthorization == .reducedAccuracy
            fail(needsSettings ? "Turn on Precise Location for a nearby map." : "Location is uncertain. Try again outside.")
            return
        }
        stopLocating()
        fetch(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude,
              accuracy: fix.horizontalAccuracy, stamp: Int(fix.timestamp.timeIntervalSince1970))
    }

    private func stopLocating() {
        locator?.delegate = nil
        locator?.stopUpdatingLocation()
        locator = nil
    }

    private func fail(_ message: String) {
        stopLocating()
        step = .idle
        retryDownload = !needsSettings
        problem = message
    }

    func cancel() {
        stopAssist()
        generation = UUID()
        stopLocating()
        download?.cancel()
        download = nil
        automaticFetch = nil
        endTime()
        step = .idle
    }

    private func setMarker(_ value: MapStart?) {
        markerExpiry?.cancel()
        marker = value
        guard let stamp = value?.packet()?.last else { return }
        let seconds = max(1, stamp + 121 - Packet.now)
        markerExpiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.marker = nil
        }
    }

    private func fetch(latitude: Double, longitude: Double, accuracy: Double, stamp: Int,
                       trigger: AreaRefresh.Trigger? = nil) {
        automaticFetch = trigger
        step = .loading(0)
        let token = UUID()
        generation = token
        let intended = link?.identity
        download = Task { [weak self] in
            do {
                let area = try await NearbyMaps.download(latitude: latitude, longitude: longitude) { [weak self] n in
                    await self?.progress(n, token: token)
                }
                try Task.checkCancellation()
                guard let self, self.generation == token else { return }
                guard self.link?.identity == intended,
                      trigger == nil || (self.automatic && self.precise &&
                          (trigger == .exit ? self.backgroundAllowed :
                            self.visit.visible && UIApplication.shared.applicationState == .active)) else {
                    self.cancel()
                    return
                }
                let item = SavedArea(area: area, date: Date(), recipient: intended,
                                     automatic: self.automatic, workout: self.workoutSync)
                do { try item.write() } catch { throw AreaError.storage }
                self.stopTransfers()
                self.saved = item
                self.deferred = false
                self.setMarker(self.authorized && self.visit.visible && trigger != .exit ? MapStart(map: area, latitude: latitude, longitude: longitude,
                                                           accuracy: accuracy, stamp: stamp) : nil)
                self.download = nil
                self.step = .idle
                self.automaticFetch = nil
                self.synchronizeBoundary()
                self.notifyWatch(open: trigger == nil)
                self.endTime()
            } catch {
                guard !Task.isCancelled, let self, self.generation == token else { return }
                if trigger != nil {
                    self.deferred = true
                    self.cancel()
                    return
                }
                self.fail((error as? AreaError ?? .unavailable).localizedDescription)
            }
        }
    }

    private func progress(_ n: Int, token: UUID) {
        if generation == token { step = .loading(n) }
    }

    func send() {
        needsSettings = false
        retryDownload = false
        guard var item = saved, let identity = link?.identity else { return }
        if item.recipient != identity {
            setMarker(nil)
            item.automatic = false
            item.workout = workoutSync
            item.recipient = identity
            item.installed = []
            do { try item.write() } catch { problem = AreaError.storage.localizedDescription; return }
            saved = item
            synchronizeBoundary()
        }
        notifyWatch(open: true)
    }

    func notifyWatch(open: Bool = false, forcePrimary: Bool = false) {
        guard authorized, let link, link.connected else { return }
        // A workout-only watch can receive streets without a standalone app launch.
        let standalone = link.installed[Peer.wayloom.id] != false
        if standalone && jobs[.wayloom] == nil && (open || forcePrimary || !installed(.wayloom)) {
            link.send(["op": "areaReady", "t": Packet.now, "v": 1], to: .wayloom, transient: true)
        }
        if open || !installed(.wayrun) { notifyWorkout() }
        guard open else { return }
        openTask?.cancel()
        guard standalone else { return }
        openTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self, self.authorized, self.jobs.isEmpty,
                  self.link?.installed[Peer.wayloom.id] != false,
                  UIApplication.shared.applicationState == .active else { return }
            self.link?.openMap()
        }
    }

    func stopTransfers() {
        for item in expiry.values { item.cancel() }
        openTask?.cancel()
        expiry = [:]
        jobs = [:]
    }

    func forgetRecipient() {
        needsSettings = false
        retryDownload = false
        setMarker(nil)
        cancel()
        stopTransfers()
        revokeWorkout()
        guard var area = saved else { return }
        try? PrivateStore.delete(.areaSync)
        area.automatic = false
        area.workout = false
        area.recipient = nil
        area.installed = []
        saved = area
        synchronizeBoundary()
        do { try area.write() }
        catch { problem = "Unlock your iPhone to save the change." }
    }

    func remove() {
        needsSettings = false
        retryDownload = false
        setMarker(nil)
        cancel()
        stopTransfers()
        do {
            try SavedArea.remove()
            try? PrivateStore.delete(.areaSync)
            saved = nil
            synchronizeBoundary()
        }
        catch { problem = "Couldn’t remove this map. Unlock the iPhone and try again." }
    }

    func handle(_ packet: Packet, link: WatchLink) {
        if waitingForUnlock && UIApplication.shared.isProtectedDataAvailable { restore() }
        let peer = packet.peer
        let idle = packet.reply("idle", session: 0)
        let foreground = UIApplication.shared.applicationState == .active
        let request = peer == .wayloom && packet.operation == "area" && packet.session == 0
        if request, foreground, link.connected, link.identity != nil, packet.value == 1,
           abs(packet.timestamp - Packet.now) <= 10 {
            showMaps.send()
            refreshStart(explicit: true)
        }
        guard peer == .wayloom || (peer == .wayrun && workoutSync),
              let identity = link.identity, identity == self.link?.identity,
              var item = saved, item.recipient == identity else {
            link.send(idle, to: peer, transient: true)
            return
        }
        var state = jobs[peer]
        if packet.operation == "area" {
            openTask?.cancel()
            state = try? RouteOffer(map: item.area, peer: peer, watch: identity, names: packet.index == 2)
        }
        guard var job = state, var fields = job.respond(packet, watch: identity) else {
            link.send(idle, to: peer, transient: true)
            return
        }
        // A verified, bound recipient can reconcile a missed transient hint
        // without ever granting the watch permission to request location.
        if packet.operation == "area" { fields["auto"] = automatic ? 1 : 0 }
        if request, foreground, visit.visible, let pin = marker?.packet() {
            fields["pin"] = pin
        }
        expiry[peer]?.cancel()
        if job.complete {
            let added = item.installed.insert(peer.rawValue).inserted
            if added { saved = item; try? item.write() }
            jobs[peer] = nil
            expiry[peer] = nil
        } else {
            if item.installed.remove(peer.rawValue) != nil { saved = item; try? item.write() }
            jobs[peer] = job
            let session = job.id
            expiry[peer] = Task { [weak self] in
                try? await Task.sleep(for: .seconds(32))
                guard !Task.isCancelled, let self, self.jobs[peer]?.id == session else { return }
                self.jobs[peer] = nil
            }
        }
        link.send(fields, to: peer, transient: true)
    }
}

// A Workout field has its own storage and pulls its own copy. This
// preference never starts a download, a location check or a watch app.
extension AreaModel {
    func notifyWorkout() {
        guard workoutSync, authorized, jobs[.wayrun] == nil, let link, link.connected else { return }
        link.send(["op": "areaReady", "t": Packet.now, "v": 1], to: .wayrun, transient: true)
    }

    func setWorkoutSync(_ enabled: Bool) {
        guard let identity = link?.identity, enabled != workoutSync else { return }
        needsSettings = false
        retryDownload = false
        if enabled {
            guard !waitingForUnlock else {
                problem = "Unlock your iPhone to enable Workout map sync."
                return
            }
            do {
                try grantWorkout(identity, migrating: false)
                notifyWorkout()
            } catch {
                problem = "Couldn’t enable Workout map sync. Unlock your iPhone and check storage."
            }
        } else {
            revokeWorkout()
            if authorized, var item = saved {
                item.workout = false
                item.installed.remove(Peer.wayrun.rawValue)
                saved = item
                // Revocation also invalidates the key, even if this file is locked.
                try? item.write()
            }
        }
    }

    private func grantWorkout(_ identity: Data, migrating: Bool) throws {
        try PrivateStore.save(identity, in: .workoutSync)
        if authorized, var item = saved {
            item.workout = true
            if !migrating { item.installed.remove(Peer.wayrun.rawValue) }
            do { try item.write() }
            catch { revokeWorkout(); throw error }
            saved = item
        }
        retryWorkoutRead = false
        retryWorkoutRevocation = false
        workoutRecipient = identity
    }

    private func revokeWorkout() {
        workoutRecipient = nil
        retryWorkoutRead = false
        expiry.removeValue(forKey: .wayrun)?.cancel()
        jobs[.wayrun] = nil
        // A non-identity sentinel also prevents a stale pre-switch receipt
        // from being migrated if the old area cannot be read during forget.
        let legacy = saved?.workout == nil && saved?.installed.contains(Peer.wayrun.rawValue) == true
        let deleted = (try? PrivateStore.delete(.workoutSync)) != nil
        retryWorkoutRevocation = (!deleted || waitingForUnlock || legacy) &&
            (try? PrivateStore.save(Data([0]), in: .workoutSync)) == nil
        if retryWorkoutRevocation {
            problem = "Workout map sync stopped. Unlock your iPhone to save the change before restarting."
        }
    }

    private func restoreWorkout() {
        workoutRecipient = nil
        retryWorkoutRead = false
        guard !retryWorkoutRevocation, let identity = link?.identity else { return }
        do {
            if let consent = try PrivateStore.load(.workoutSync) {
                guard consent != Data([0]) else { return }
                guard consent == identity, !authorized || saved?.workout == true else {
                    revokeWorkout()
                    return
                }
                workoutRecipient = identity
            } else if authorized, let item = saved, item.workout == nil,
                      item.installed.contains(Peer.wayrun.rawValue) {
                // Only a completed field transfer for this map and watch
                // can carry previous behavior forward on upgrade.
                try grantWorkout(identity, migrating: true)
            }
        } catch {
            retryWorkoutRead = true
        }
    }
}

// The system monitors one circular boundary and low-power significant
// movement, only for the currently selected watch. No continuous GPS or
// location history is needed.
extension AreaModel {
    private var precise: Bool {
        guard let access else { return false }
        return (access.authorizationStatus == .authorizedAlways ||
                access.authorizationStatus == .authorizedWhenInUse) &&
            access.accuracyAuthorization == .fullAccuracy
    }

    private var backgroundAllowed: Bool {
        precise && access?.authorizationStatus == .authorizedAlways &&
            UIApplication.shared.backgroundRefreshStatus == .available
    }

    func setAutomatic(_ enabled: Bool) {
        needsSettings = false
        retryDownload = false
        guard var item = saved, let recipient = item.recipient, authorized, automatic != enabled else { return }
        item.automatic = enabled
        if enabled {
            do {
                try PrivateStore.save(recipient, in: .areaSync)
                try item.write()
            } catch {
                try? PrivateStore.delete(.areaSync)
                problem = "Couldn’t enable sync. Check iPhone storage."
                return
            }
        } else {
            stopAutomatic()
            let revoked = (try? PrivateStore.delete(.areaSync)) != nil
            do { try item.write() }
            catch {
                if !revoked {
                    needsSettings = true
                    problem = "Couldn’t save your choice. Turn off location access in Settings before restarting."
                }
            }
        }
        saved = item
        synchronizeBoundary()
        // No Always prompt until someone turns on this exact switch.
        guard enabled, let access else { return }
        notifyWatch(forcePrimary: true)
        if installed(.wayrun) { notifyWorkout() }
        if access.authorizationStatus == .authorizedWhenInUse {
            access.requestAlwaysAuthorization()
        } else if access.authorizationStatus == .notDetermined {
            access.requestWhenInUseAuthorization()
        }
        if visit.visible && !busy && precise {
            if assist == nil { requestFix(CLLocationManager(), trigger: .visit) }
            else if checking == nil { checking = .visit }
        }
    }

    private func stopAutomatic() {
        if automaticFetch != nil { cancel() }
        if checking != nil { stopAssist() }
        endTime()
        watched = nil
        boundary.stop()
        stopMovementMonitoring()
        access?.delegate = nil
        access = nil
        deferred = false
        coverage = .disabled
    }

    private func synchronizeBoundary() {
        guard automatic, let map else { stopAutomatic(); return }
        if access == nil {
            let monitor = CLLocationManager()
            access = monitor
            monitor.delegate = self
        }
        guard backgroundAllowed else {
            stopMovementMonitoring()
            if automaticFetch == .exit || (automaticFetch != nil && !precise) { cancel() }
            if checking == .exit || (checking != nil && !precise) { stopAssist(); endTime() }
            watched = nil
            boundary.stop()
            coverage = precise ? .foreground : .permission
            return
        }
        // CLMonitor may be unable to reattach while the screen is locked;
        // a significant-change event can still wake the opted-in app and
        // retry a missed or failed boundary without a foreground scene.
        if !movementMonitoring, CLLocationManager.significantLocationChangeMonitoringAvailable() {
            movementMonitoring = true
            checkedMovementCleanup = true
            access?.startMonitoringSignificantLocationChanges()
        }
        let region = AreaRefresh(map)
        guard watched != region else { return }
        watched = region
        coverage = .background
        boundary.watch(latitude: region.latitude, longitude: region.longitude, radius: region.radius,
                       onExit: { [weak self] in self?.didExit(region) },
                       onFailure: { [weak self] in
            guard let self, self.watched == region else { return }
            self.watched = nil
            self.coverage = .failed
        })
    }

    private func stopMovementMonitoring() {
        // A previous process may have left the system subscription armed.
        // Clean it up even on a disabled cold launch, without requesting a fix.
        if movementMonitoring || !checkedMovementCleanup {
            (access ?? CLLocationManager()).stopMonitoringSignificantLocationChanges()
            checkedMovementCleanup = true
        }
        movementMonitoring = false
        lastMovementCheck = nil
    }

    private func movement(_ location: CLLocation) {
        guard movementMonitoring, automatic, backgroundAllowed, let map, let date,
              !busy, assist == nil, time == .invalid else { return }
        let now = Date()
        if let lastMovementCheck, now.timeIntervalSince(lastMovementCheck) < 120 { return }
        let region = AreaRefresh(map)
        guard region.movementMayLeave(latitude: location.coordinate.latitude,
                  longitude: location.coordinate.longitude, accuracy: location.horizontalAccuracy,
                  timestamp: location.timestamp, saved: date, now: now) else { return }
        lastMovementCheck = now
        // A precise movement fix already satisfying the normal refresh policy
        // avoids spending the short wake window on another GPS request.
        let decision = region.decision(trigger: .exit, enabled: automatic, selected: authorized,
            precise: precise, backgroundAllowed: backgroundAllowed, latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude, accuracy: location.horizontalAccuracy,
            timestamp: location.timestamp, saved: date, now: now)
        if decision == .refresh { beginBackgroundCheck(region, fix: location) }
        else if decision == .retryOnVisit { beginBackgroundCheck(region) }
    }

    private func didExit(_ region: AreaRefresh) {
        guard watched == region else { return }
        beginBackgroundCheck(region)
    }

    private func beginBackgroundCheck(_ region: AreaRefresh, fix: CLLocation? = nil) {
        guard automatic, backgroundAllowed, let map, AreaRefresh(map) == region, !busy, assist == nil,
              time == .invalid else { return }
        let token = UUID()
        timeGeneration = token
        time = UIApplication.shared.beginBackgroundTask(withName: "Update nearby streets") { [weak self] in
            Task { @MainActor in
                guard let self, self.timeGeneration == token, self.time != .invalid else { return }
                self.deferred = true
                self.cancel()
            }
        }
        guard time != .invalid || UIApplication.shared.applicationState == .active else {
            deferred = true
            return
        }
        if let fix {
            checking = .exit
            finishAssist(fix)
        } else {
            requestFix(CLLocationManager(), trigger: .exit)
        }
    }

    private func endTime() {
        if time != .invalid {
            let id = time
            time = .invalid
            timeGeneration = UUID()
            UIApplication.shared.endBackgroundTask(id)
        }
    }
}
