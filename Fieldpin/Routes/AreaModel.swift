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
        _ = try value.area.encoded()
        return value
    }

    func write() throws {
        var folder = Self.directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        let data = try JSONEncoder().encode(self)
        guard data.count <= 400_000 else { throw AreaError.storage }
        try data.write(to: Self.file, options: [.atomic, .completeFileProtection])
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

    var map: NearbyArea? { saved?.area }
    var date: Date? { saved?.date }
    var busy: Bool { step != .idle }
    var authorized: Bool {
        guard let identity = link?.identity else { return false }
        return saved?.recipient == identity
    }

    func installed(_ peer: Peer) -> Bool {
        authorized && saved?.installed.contains(peer.rawValue) == true
    }

    func configure(_ link: WatchLink) {
        self.link = link
        do { saved = try SavedArea.read() }
        catch { problem = "Unlock the iPhone to open your map." }
    }

    func showMap(_ visible: Bool) {
        visit.show(visible)
        if visible { refreshStart() }
        else { stopAssist(); setMarker(nil) }
    }

    private func refreshStart(explicit: Bool = false) {
        guard visit.visible, assist == nil, authorized, !busy, link?.connected == true,
              UIApplication.shared.applicationState == .active else { return }
        // Never prompt for permission or contact a tile server on a return visit.
        let manager = CLLocationManager()
        let allowed = manager.authorizationStatus == .authorizedWhenInUse ||
            manager.authorizationStatus == .authorizedAlways
        guard visit.begin(eligible: allowed, alreadyFresh: marker?.packet() != nil, explicit: explicit)
        else { return }
        assist = manager
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.delegate = self
        manager.requestLocation()
        assistTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled { self?.stopAssist() }
        }
    }

    private func stopAssist() {
        assistTimeout?.cancel()
        assistTimeout = nil
        assist?.delegate = nil
        assist?.stopUpdatingLocation()
        assist = nil
    }

    private func finishAssist(_ location: CLLocation?) {
        stopAssist()
        guard visit.visible, UIApplication.shared.applicationState == .active,
              let location, let area = map, authorized, !busy, let link, link.connected,
              let hint = MapStart(map: area, latitude: location.coordinate.latitude,
                                  longitude: location.coordinate.longitude, accuracy: location.horizontalAccuracy,
                                  stamp: Int(location.timestamp.timeIntervalSince1970)) else { return }
        setMarker(hint)
        if jobs[.wayloom] == nil {
            link.send(["op": "areaReady", "v": 1, "t": Packet.now], to: .wayloom, transient: true)
        }
    }

    func useMyArea() {
        guard !busy else { return }
        stopAssist()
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
        if manager === assist {
            if manager.authorizationStatus != .authorizedAlways && manager.authorizationStatus != .authorizedWhenInUse {
                stopAssist()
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
        if manager === assist { stopAssist(); return }
        guard manager === locator else { return }
        fail("Can’t find your area. Move near a window or outside and try again.")
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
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
        problem = message
    }

    func cancel() {
        stopAssist()
        generation = UUID()
        stopLocating()
        download?.cancel()
        download = nil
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

    private func fetch(latitude: Double, longitude: Double, accuracy: Double, stamp: Int) {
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
                let item = SavedArea(area: area, date: Date(), recipient: intended)
                do { try item.write() } catch { throw AreaError.storage }
                self.stopTransfers()
                self.saved = item
                self.setMarker(self.authorized ? MapStart(map: area, latitude: latitude, longitude: longitude,
                                                           accuracy: accuracy, stamp: stamp) : nil)
                self.download = nil
                self.step = .idle
                self.notifyWatch(open: true)
            } catch {
                guard !Task.isCancelled, let self, self.generation == token else { return }
                self.fail((error as? AreaError ?? .unavailable).localizedDescription)
            }
        }
    }

    private func progress(_ n: Int, token: UUID) {
        if generation == token { step = .loading(n) }
    }

    func send() {
        guard var item = saved, let identity = link?.identity else { return }
        if item.recipient != identity {
            setMarker(nil)
            item.recipient = identity
            item.installed = []
            do { try item.write() } catch { problem = AreaError.storage.localizedDescription; return }
            saved = item
        }
        notifyWatch(open: true)
    }

    func notifyWatch(open: Bool = false) {
        guard authorized, let link, link.connected else { return }
        let hint: [String: Any] = ["op": "areaReady", "t": Packet.now, "v": 1]
        for peer in [Peer.wayloom, Peer.wayrun] where jobs[peer] == nil && (open || !installed(peer)) {
            link.send(hint, to: peer, transient: true)
        }
        openTask?.cancel()
        guard open else { return }
        openTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self, self.authorized, self.jobs.isEmpty,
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
        setMarker(nil)
        cancel()
        stopTransfers()
        guard var area = saved else { return }
        area.recipient = nil
        area.installed = []
        saved = area
        do { try area.write() }
        catch { problem = "Unlock your iPhone to save the change." }
    }

    func remove() {
        setMarker(nil)
        cancel()
        stopTransfers()
        do { try SavedArea.remove(); saved = nil }
        catch { problem = "Couldn’t remove this map. Unlock the iPhone and try again." }
    }

    func handle(_ packet: Packet, link: WatchLink) {
        let peer = packet.peer
        let idle = packet.reply("idle", session: 0)
        let foreground = UIApplication.shared.applicationState == .active
        let request = peer == .wayloom && packet.operation == "area" && packet.session == 0
        if request, foreground, link.connected, link.identity != nil, packet.value == 1,
           abs(packet.timestamp - Packet.now) <= 10 {
            showMaps.send()
            refreshStart(explicit: true)
        }
        guard peer == .wayloom || peer == .wayrun, let identity = link.identity,
              var item = saved, item.recipient == identity else {
            link.send(idle, to: peer, transient: true)
            return
        }
        var state = jobs[peer]
        if packet.operation == "area" {
            openTask?.cancel()
            state = try? RouteOffer(map: item.area, peer: peer, watch: identity)
        }
        guard var job = state, var fields = job.respond(packet, watch: identity) else {
            link.send(idle, to: peer, transient: true)
            return
        }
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
