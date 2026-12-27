import SwiftUI
import FieldpinKit

@MainActor
final class HomeModel: ObservableObject {
    private struct Configuration: Codable {
        var endpoint: HomeEndpoint
        var favorites: [Favorite]
        var pairedWatch: Data?
    }

    @Published private(set) var favorites: [Favorite] = []
    @Published private(set) var address: String?
    @Published private(set) var enabled = false
    @Published private(set) var busy = false
    @Published var message: String?

    private var settings: Configuration?
    private var gate = SessionGate()
    private var pending: Task<Void, Never>?
    private var lastSnapshot: [HomeState] = []
    private var syncedAt: Date?
    private var watch: Data?

    init() {
        do {
            if let bytes = try PrivateStore.load(.home) {
                let config = try JSONDecoder().decode(Configuration.self, from: bytes)
                guard config.favorites.count <= 8,
                      config.favorites.allSatisfy({ Favorite(id: $0.id, name: $0.name) != nil })
                else { throw ServiceError.badData }
                update(config)
            }
        } catch {
            message = "Couldn’t read Home settings. Unlock your iPhone and try again."
        }
    }

    private func update(_ config: Configuration?) {
        resetSession()
        settings = config
        address = config?.endpoint.origin.absoluteString
        favorites = config?.favorites ?? []
        enabled = watch != nil && config?.pairedWatch == watch && !favorites.isEmpty
    }

    func selectWatch(_ id: Data?) {
        watch = id
        update(settings)
    }

    func loadFavorites() async throws -> [Favorite] {
        guard let settings else { throw ServiceError.invalidAddress }
        return try await settings.endpoint.entities()
    }

    func save(_ chosen: [Favorite], endpoint: HomeEndpoint? = nil) throws {
        guard let server = endpoint ?? settings?.endpoint, (1...8).contains(chosen.count),
              Set(chosen.map(\.id)).count == chosen.count,
              Set(chosen.map { $0.watchName.lowercased() }).count == chosen.count else {
            throw ServiceError.invalidCommand
        }
        let config = Configuration(endpoint: server, favorites: chosen, pairedWatch: watch)
        try PrivateStore.save(JSONEncoder().encode(config), in: .home)
        update(config)
        message = nil
    }

    func share(_ value: Bool) {
        guard var config = settings, !value || watch != nil else { return }
        config.pairedWatch = value ? watch : nil
        do {
            try PrivateStore.save(JSONEncoder().encode(config), in: .home)
            update(config)
            message = nil
        } catch { message = "Couldn’t change access. Unlock your iPhone and try again." }
    }

    func remove() {
        do {
            try PrivateStore.delete(.home)
            update(nil)
            message = nil
        } catch { message = "Unlock your iPhone to remove this connection." }
    }

    func resetSession() {
        pending?.cancel()
        pending = nil
        busy = false
        gate = SessionGate()
        lastSnapshot = []
        syncedAt = nil
    }

    private static func fetch(_ config: Configuration) async -> [HomeState] {
        await withTaskGroup(of: (Int, HomeState).self) { group in
            for (i, item) in config.favorites.enumerated() {
                group.addTask {
                    let state = try? await config.endpoint.state(of: item)
                    return (i, state ?? HomeState(unavailable: item))
                }
            }
            var results = config.favorites.map(HomeState.init(unavailable:))
            for await (i, value) in group { results[i] = value }
            return results
        }
    }

    func handle(_ packet: Packet, link: WatchLink) {
        guard packet.peer == .roomtap else { return }
        guard enabled, let config = settings, let watch, watch == link.identity,
              config.pairedWatch == watch else {
            respond(packet, link: link, status: "setup", states: [])
            return
        }
        guard !busy else { respond(packet, link: link, status: "busy", states: []); return }
        let action = packet.operation != "sync"
        if action {
            guard let i = packet.index, lastSnapshot.indices.contains(i), lastSnapshot[i].available,
                  lastSnapshot[i].favorite.kind.canControl, let syncedAt,
                  (0...55).contains(Date().timeIntervalSince(syncedAt)),
                  gate.consume(packet) else {
                respond(packet, link: link, status: "expired", states: [])
                return
            }
        } else {
            gate = SessionGate()
        }
        busy = true
        let session = gate.id
        pending = Task { [weak self, weak link] in
            guard let self, let link, session == self.gate.id, !Task.isCancelled else { return }
            var states = self.lastSnapshot
            var status = "ok"
            if action, let i = packet.index, let value = packet.value {
                let percent = packet.operation == "level" ? value : nil
                let desired = percent != nil || value == 1
                do {
                    states[i] = try await config.endpoint.apply(config.favorites[i], power: desired, percent: percent)
                    if states[i].isOn != desired { status = "check" }
                } catch {
                    states[i] = HomeState(unavailable: config.favorites[i])
                    status = "check"
                }
            } else {
                states = await Self.fetch(config)
            }
            guard !Task.isCancelled, session == self.gate.id, self.watch == link.identity else { return }
            self.lastSnapshot = states
            self.syncedAt = Date()
            self.busy = false
            self.pending = nil
            self.respond(packet, link: link, status: status, states: states)
        }
    }

    private func respond(_ packet: Packet, link: WatchLink, status: String, states: [HomeState]) {
        var reply = packet.reply("home", session: states.isEmpty ? 0 : gate.id)
        reply["state"] = status
        reply["rows"] = states.map(\.watchRow)
        link.send(reply, to: .roomtap, transient: true)
    }
}
