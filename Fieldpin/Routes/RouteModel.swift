import SwiftUI
import FieldpinKit

struct SavedRoute: Identifiable, Sendable {
    let key: UUID?
    let trail: Trail
    var id: String { key?.uuidString ?? "example" }
    var example: Bool { key == nil }
}

private enum LocalFiles {
    static var directory: URL {
        URL.applicationSupportDirectory.appending(component: "Wayloom", directoryHint: .isDirectory)
    }

    static func file(_ key: UUID) -> URL { directory.appending(component: key.uuidString + ".json") }

    static func read(_ url: URL, max: Int) throws -> Data {
        guard url.isFileURL else { throw TrailError.damaged }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let meta = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard meta.isRegularFile == true, meta.isSymbolicLink != true,
              let length = meta.fileSize, length <= max else {
            throw max > 5_000_000 ? TrailError.mapTooBig : TrailError.oversized
        }
        let source = try FileHandle(forReadingFrom: url)
        defer { try? source.close() }
        guard let data = try source.read(upToCount: max + 1), data.count == length, data.count <= max else {
            throw TrailError.damaged
        }
        return data
    }

    static func save(_ trail: Trail, key: UUID) throws {
        var root = directory
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try root.setResourceValues(flags)
        let bytes = try JSONEncoder().encode(trail)
        try bytes.write(to: file(key), options: [.atomic, .completeFileProtection])
    }

    static func load() -> [SavedRoute] {
        var routes: [SavedRoute] = []
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for item in files.prefix(24) where item.pathExtension == "json" {
            guard let key = UUID(uuidString: item.deletingPathExtension().lastPathComponent),
                  let bytes = try? read(item, max: 500_000),
                  let trail = try? Trail.fromArchive(bytes) else { continue }
            routes.append(SavedRoute(key: key, trail: trail))
        }
        routes.sort { $0.trail.name.localizedStandardCompare($1.trail.name) == .orderedAscending }
        if let url = Bundle.main.url(forResource: "Reservoir", withExtension: "json"),
           let data = try? Data(contentsOf: url), let trail = try? Trail.fromArchive(data) {
            routes.append(SavedRoute(key: nil, trail: trail))
        }
        return routes
    }
}

@MainActor
final class RouteModel: ObservableObject {
    @Published private(set) var library: [SavedRoute] = []
    @Published private(set) var selected: SavedRoute?
    @Published private(set) var busy = false
    @Published private(set) var offer: RouteOffer?
    @Published private(set) var saved = false
    @Published var problem: String?
    private var loaded = false
    private var timeout: Task<Void, Never>?

    func load() async {
        guard !loaded else { return }
        loaded = true
        busy = true
        let items = await Task.detached(priority: .userInitiated) { LocalFiles.load() }.value
        library = items
        selected = items.first
        busy = false
    }

    func select(_ route: SavedRoute) {
        guard !busy else { return }
        stop()
        selected = route
    }

    func removeSelected() {
        guard !busy, let key = selected?.key else { return }
        stop()
        do {
            try FileManager.default.removeItem(at: LocalFiles.file(key))
            library.removeAll { $0.key == key }
            selected = library.first
        } catch { problem = "The route couldn’t be removed. Please try again." }
    }

    func importFile(_ url: URL, map: Bool) {
        guard !busy, offer == nil else { return }
        let existing = map ? selected : nil
        guard !map || existing?.key != nil else { return }
        guard map || library.filter({ !$0.example }).count < 24 else {
            problem = "Remove a saved route before adding another."
            return
        }
        busy = true
        saved = false
        Task {
            defer { busy = false }
            do {
                let item = try await Task.detached(priority: .userInitiated) {
                    let trail: Trail
                    if let existing {
                        let data = try LocalFiles.read(url, max: 10_000_000)
                        trail = try existing.trail.addingMap(data)
                    } else {
                        let data = try LocalFiles.read(url, max: 5_000_000)
                        trail = try Trail.readGPX(data, named: url.deletingPathExtension().lastPathComponent)
                    }
                    let key = existing?.key ?? UUID()
                    _ = try trail.encoded()
                    try LocalFiles.save(trail, key: key)
                    return SavedRoute(key: key, trail: trail)
                }.value
                library.removeAll { $0.key == item.key }
                library.insert(item, at: 0)
                selected = item
            } catch let error as TrailError {
                problem = error.localizedDescription
            } catch {
                problem = "Save the file on this iPhone and try again."
            }
        }
    }

    func begin(_ link: WatchLink) {
        guard let selected, !busy, offer == nil else { return }
        guard let watch = link.identity, link.connected else {
            problem = "Bring the watch nearby and open Garmin Connect."
            return
        }
        do {
            let job = try RouteOffer(selected.trail, watch: watch)
            saved = false
            offer = job
            UIApplication.shared.isIdleTimerDisabled = true
            timeout?.cancel()
            timeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(300))
                guard !Task.isCancelled, let self, self.offer?.id == job.id else { return }
                self.stop()
                self.problem = "The transfer expired. Choose Send to watch to try again."
            }
        } catch { problem = "This route is too detailed for the watch." }
    }

    func stop(finished: Bool = false) {
        if offer != nil { UIApplication.shared.isIdleTimerDisabled = false }
        timeout?.cancel()
        timeout = nil
        offer = nil
        saved = finished
    }

    func handle(_ request: Packet, link: WatchLink) {
        guard var job = offer, let identity = link.identity,
              let fields = job.respond(request, watch: identity) else {
            link.send(request.reply("idle", session: 0), to: .wayloom, transient: true)
            return
        }
        if job.complete { stop(finished: true) } else { offer = job }
        let id = job.id
        link.send(fields, to: .wayloom, transient: true) { [weak self] ok in
            guard !ok, let self, self.offer?.id == id else { return }
            self.stop()
            self.problem = "Watch disconnected. Check the route on Wayloom before trying again."
        }
    }
}
