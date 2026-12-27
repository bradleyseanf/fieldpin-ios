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
    @Published private(set) var states: [HomeState] = []
    @Published private(set) var updating = false
    @Published private(set) var working: String?
    private var rotation: (id: UUID, task: Task<HomeEndpoint, Error>)?
    private var revision = UUID()
    private var snapshotVersion = UUID()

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
        revision = UUID()
        rotation?.task.cancel()
        rotation = nil
        updating = false
        working = nil
        if settings?.endpoint.origin != config?.endpoint.origin || favorites != config?.favorites {
            states = []
        }
        settings = config
        address = config?.endpoint.origin.absoluteString
        favorites = config?.favorites ?? []
        enabled = watch != nil && config?.pairedWatch == watch && !favorites.isEmpty
    }

    func selectWatch(_ id: Data?) {
        watch = id
        update(settings)
    }

    func connect(_ endpoint: HomeEndpoint) throws {
        guard settings == nil else { throw ServiceError.invalidCommand }
        let config = Configuration(endpoint: endpoint, favorites: [], pairedWatch: nil)
        try PrivateStore.save(JSONEncoder().encode(config), in: .home)
        update(config)
        message = nil
    }

    // The watch and phone can request a refresh at the same time. A result
    // must never recreate a connection that the user removed in the meantime.
    private func authorized(force: Bool = false) async throws -> Configuration {
        guard var config = settings else { throw ServiceError.invalidAddress }
        guard config.endpoint.needsRefresh() || force else { return config }
        let current = revision
        let endpoint = config.endpoint
        let refresh = rotation ?? (id: UUID(), task: Task { try await endpoint.renewed() })
        rotation = refresh
        defer { if rotation?.id == refresh.id { rotation = nil } }
        do {
            let renewed = try await refresh.task.value
            guard revision == current, settings != nil else { throw CancellationError() }
            config.endpoint = renewed
            try PrivateStore.save(JSONEncoder().encode(config), in: .home)
            settings = config
            return config
        } catch ServiceError.denied {
            if revision == current {
                try PrivateStore.delete(.home)
                update(nil)
                message = "Your session ended. Sign in again."
            }
            throw ServiceError.denied
        }
    }

    func loadFavorites() async throws -> [Favorite] {
        let config = try await authorized()
        do { return try await config.endpoint.entities() }
        catch ServiceError.denied {
            let updated = try await authorized(force: true)
            return try await updated.endpoint.entities()
        }
    }

    func save(_ chosen: [Favorite], sharing: Bool) throws {
        guard let server = settings?.endpoint, (1...8).contains(chosen.count),
              Set(chosen.map(\.id)).count == chosen.count,
              Set(chosen.map { $0.watchName.lowercased() }).count == chosen.count else {
            throw ServiceError.invalidCommand
        }
        let config = Configuration(endpoint: server, favorites: chosen, pairedWatch: sharing ? watch : nil)
        try PrivateStore.save(JSONEncoder().encode(config), in: .home)
        update(config)
        message = nil
    }

    func refreshStates() async {
        guard !favorites.isEmpty, !updating, working == nil, !busy else { return }
        let initialSnapshot = snapshotVersion
        let current = revision
        updating = true
        defer { if current == revision { updating = false } }
        do {
            let config = try await authorized()
            let result = await Self.fetch(config)
            guard current == revision, initialSnapshot == snapshotVersion,
                  !Task.isCancelled, working == nil, !busy else { return }
            states = result
            if result.allSatisfy({ !$0.available }) { message = "Check your server or Wi-Fi." }
            else { message = nil }
        } catch {
            if current == revision && !Task.isCancelled { message = "Couldn’t refresh. Pull to try again." }
        }
    }

    func power(_ state: HomeState, on: Bool) async {
        guard state.isOn != on else { return }
        await change(.power(on), for: state)
    }

    func change(_ change: HomeChange, for state: HomeState) async {
        guard change.allowed(on: state), working == nil,
              !busy, !updating, states.contains(state) else { return }
        let current = revision
        working = state.favorite.id
        defer { if revision == current { working = nil } }
        do {
            let config = try await authorized()
            guard revision == current, config.favorites.contains(state.favorite), !Task.isCancelled else { return }
            let updated = try await config.endpoint.apply(change, to: state)
            guard current == revision, let i = states.firstIndex(of: state) else { return }
            states[i] = updated
            if lastSnapshot.indices.contains(i), lastSnapshot[i].favorite == updated.favorite {
                lastSnapshot[i] = updated
            }
            message = change.confirmed(by: updated) ? nil : "Check this device in Home Assistant."
        } catch {
            if revision == current { message = "Couldn’t confirm this change. Pull to refresh." }
        }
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
        guard let server = settings?.endpoint else { return }
        do {
            try PrivateStore.delete(.home)
            update(nil)
            message = nil
            let cleared = revision
            Task {
                do { try await server.revoke() }
                catch {
                    if cleared == revision {
                        message = "Removed here. End the Fieldpin session in Home Assistant under Profile and Security."
                    }
                }
            }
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
        guard !busy, working == nil else { respond(packet, link: link, status: "busy", states: []); return }
        let action = packet.operation != "sync"
        if action {
            guard let i = packet.index, lastSnapshot.indices.contains(i), lastSnapshot[i].available,
                  let change = packet.homeChange, change.allowed(on: lastSnapshot[i]), let syncedAt,
                  (0...55).contains(Date().timeIntervalSince(syncedAt)),
                  gate.consume(packet) else {
                respond(packet, link: link, status: "expired", states: [])
                return
            }
        } else {
            gate = SessionGate()
        }
        snapshotVersion = UUID()
        busy = true
        let session = gate.id
        pending = Task { [weak self, weak link] in
            guard let self, let link, session == self.gate.id, !Task.isCancelled else { return }
            let config: Configuration
            do {
                config = try await self.authorized()
                guard !Task.isCancelled, self.gate.id == session, config.pairedWatch == self.watch,
                      self.watch == link.identity else { return }
            } catch {
                if self.gate.id == session { self.busy = false; self.pending = nil }
                if self.watch == link.identity {
                    self.respond(packet, link: link, status: self.enabled ? "check" : "setup", states: [])
                }
                return
            }
            var states = self.lastSnapshot
            var status = "ok"
            if action, let i = packet.index, let change = packet.homeChange {
                guard states.indices.contains(i), config.favorites.indices.contains(i),
                      states[i].favorite == config.favorites[i] else {
                    self.busy = false
                    self.pending = nil
                    self.respond(packet, link: link, status: "expired", states: [])
                    return
                }
                do {
                    states[i] = try await config.endpoint.apply(change, to: states[i])
                    if !change.confirmed(by: states[i]) { status = "check" }
                } catch {
                    states[i] = HomeState(unavailable: config.favorites[i])
                    status = "check"
                }
            } else {
                states = await Self.fetch(config)
            }
            guard !Task.isCancelled, session == self.gate.id, self.watch == link.identity else { return }
            self.lastSnapshot = states
            self.states = states
            if status == "ok" { self.message = nil }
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
        reply["colors"] = states.map(\.watchColor)
        link.send(reply, to: .roomtap, transient: true)
    }
}
