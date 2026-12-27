import SwiftUI
import CryptoKit
import FieldpinKit

@MainActor
final class WatchLink: ObservableObject {
    @Published private(set) var identity: Data?
    @Published private(set) var model: String?
    @Published private(set) var connected = false
    @Published private(set) var candidates: [String] = []
    @Published var notice: String?
    @Published var needsConnect = false

    private let radio = WatchRadio()
    private var selectionBegan: Date?
    private var generation = UUID()
    var receive: ((Packet) -> Void)?
    var disconnect: (() -> Void)?

    var status: String { model == nil ? "Choose a watch" : connected ? "Connected" : "Watch offline" }

    init() {
        radio.installRequired = { [weak self] in
            self?.selectionBegan = nil
            self?.needsConnect = true
        }
        radio.connectionChanged = { [weak self] connected in
            guard let self else { return }
            if self.connected && !connected { self.disconnect?() }
            self.connected = connected
        }
        radio.messageReceived = { [weak self] id, payload in
            guard let self, self.model != nil, self.radio.connected, let peer = Peer(id: id),
                  let request = Packet(payload, from: peer) else { return }
            self.connected = true
            self.receive?(request)
        }
        do {
            if let archived = try PrivateStore.load(.watch) { try pair(archived) }
        } catch { notice = "Unlock your iPhone to reconnect." }
    }

    func choose() {
        guard model == nil else { return }
        candidates = []
        notice = nil
        selectionBegan = Date()
        radio.choose()
    }

    func handleURL(_ url: URL) {
        guard url.scheme == "fieldpin-ciq", model == nil,
              let start = selectionBegan, (0..<180).contains(Date().timeIntervalSince(start)) else { return }
        selectionBegan = nil
        candidates = radio.candidates(url)
        if candidates.isEmpty { notice = "No watch selected in Garmin Connect." }
    }

    func cancelSelection() { candidates = [] }

    func confirm(_ index: Int) {
        guard candidates.indices.contains(index), let data = radio.archiveCandidate(index) else { return }
        do {
            try PrivateStore.save(data, in: .watch)
            try pair(data)
            notice = nil
        } catch {
            try? PrivateStore.delete(.watch)
            notice = "Couldn't connect. Try choosing your watch again."
        }
        candidates = []
    }

    private func pair(_ data: Data) throws {
        guard radio.bind(data, applications: Peer.allCases.map(\.id)) else { throw PrivateStore.Failure.unavailable }
        generation = UUID()
        identity = Data(SHA256.hash(data: data))
        model = radio.model
        connected = radio.connected
    }

    func forget() {
        do { try PrivateStore.delete(.watch) }
        catch { notice = "Unlock your iPhone to forget this watch."; return }
        disconnect?()
        radio.clear()
        generation = UUID()
        identity = nil
        model = nil
        connected = false
        candidates = []
        notice = nil
    }

    func send(_ fields: [String: Any], to peer: Peer, transient: Bool = false,
              completion: @escaping (Bool) -> Void = { _ in }) {
        guard connected, radio.connected else { completion(false); return }
        let current = generation
        radio.send(fields, app: peer.id, transient: transient) { [weak self] ok in
            Task { @MainActor in
                guard self?.generation == current else { return }
                completion(ok)
            }
        }
    }
}
