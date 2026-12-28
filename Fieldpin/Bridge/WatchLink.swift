import SwiftUI
import CryptoKit
import CoreBluetooth
import FieldpinKit

@MainActor
final class WatchLink: ObservableObject {
    @Published private(set) var identity: Data?
    @Published private(set) var model: String?
    @Published private(set) var connected = false
    @Published private(set) var candidates: [String] = []
    @Published var notice: String?
    @Published private(set) var cameraHint: String?
    @Published private(set) var stillcueLive = false
    @Published private(set) var checking = false
    @Published private(set) var installed: [UUID: Bool] = [:]
    @Published private(set) var loadingApps = false
    private var inventoryID = UUID()
    private var stillcueTimeout: Task<Void, Never>?
    private var probeTimeout: Task<Void, Never>?

    var bluetoothBlocked: Bool {
        CBManager.authorization == .denied || CBManager.authorization == .restricted
    }

    var connectionHint: String {
        if bluetoothBlocked { return "Allow Bluetooth for Fieldpin in iPhone Settings." }
        if model == nil { return "Select your watch in Garmin Connect. Then confirm it here." }
        if connected { return "Connected to this iPhone." }
        return "Check Bluetooth, then sync the watch in Garmin Connect."
    }

    func openMap() {
        guard connected else { return }
        radio.openWatchApp(Peer.wayloom.id) { _ in }
    }

    func openStillcue() {
        guard connected else { return }
        let current = generation
        // If Stillcue opened first, a launch request alone cannot wake its
        // idle screen. This transient hint only requests a fresh handshake.
        if stillcueLive { nudgeStillcue(); return }
        cameraHint = "Check your watch"
        radio.openWatchApp(Peer.stillcue.id) { [weak self] ok in
            Task { @MainActor in
                guard let self, self.generation == current, !self.stillcueLive else { return }
                self.cameraHint = ok ? "Check your watch" : "Open Stillcue on watch"
                if ok { self.nudgeStillcue() }
            }
        }
    }

    private func nudgeStillcue() {
        let hint: [String: Any] = ["op": "cameraReady", "v": 1, "t": Packet.now]
        radio.send(hint, app: Peer.stillcue.id, transient: true) { _ in }
    }

    func verifyStillcue() {
        guard connected, !checking else { return }
        let current = generation
        checking = true
        cameraHint = nil
        probeTimeout?.cancel()
        probeTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, let self, self.generation == current, self.checking else { return }
            self.checking = false
            self.cameraHint = "No answer from watch"
        }
        radio.probe(Peer.stillcue.id) { [weak self] code in
            Task { @MainActor in
                guard let self, self.generation == current, self.checking else { return }
                self.checking = false
                self.probeTimeout?.cancel()
                fieldSignal(code == 1 ? "appFound" : (code == 0 ? "appMissing" : "noStatus"))
                if self.stillcueLive { return }
                if code < 0 { self.cameraHint = "No answer from watch" }
                else if code == 0 { self.cameraHint = "Install Stillcue on watch" }
                else { self.cameraHint = "Open Stillcue on watch" }
            }
        }
    }

    private func sawCameraRequest() {
        stillcueTimeout?.cancel()
        stillcueLive = true
        cameraHint = nil
        stillcueTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(9))
            if !Task.isCancelled { self?.stillcueLive = false }
        }
    }

    func checkApps() {
        guard connected, !loadingApps else { return }
        loadingApps = true
        let id = UUID()
        inventoryID = id
        checkApp(at: 0, id: id)
    }

    private func checkApp(at index: Int, id: UUID) {
        guard id == inventoryID, connected else { return }
        guard index < WatchProduct.all.count else { loadingApps = false; return }
        let item = WatchProduct.all[index].id
        let timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, let self, self.inventoryID == id else { return }
            self.inventoryID = UUID()
            self.loadingApps = false
        }
        radio.probe(item) { [weak self] code in
            Task { @MainActor in
                timeout.cancel()
                guard let self, self.inventoryID == id, self.connected else { return }
                if code >= 0 { self.installed[item] = code == 1 }
                self.checkApp(at: index + 1, id: id)
            }
        }
    }

    private func resetRadio() {
        inventoryID = UUID()
        installed = [:]
        loadingApps = false
        stillcueTimeout?.cancel()
        probeTimeout?.cancel()
        stillcueLive = false
        cameraHint = nil
        checking = false
    }

    func reconnect() {
        guard model != nil else { choose(); return }
        do {
            guard let archived = try PrivateStore.load(.watch) else { return }
            disconnect?()
            resetRadio()
            try pair(archived)
        } catch { notice = "Unlock your iPhone to reconnect." }
    }
    @Published var needsConnect = false

    private let radio = WatchRadio()
    @Published private(set) var handoffInterrupted = false
    private var selectionBegan: Date?
    private var returnCheck: Task<Void, Never>?

    private func finishHandoff() {
        returnCheck?.cancel()
        selectionBegan = nil
        try? PrivateStore.delete(.handoff)
        handoffInterrupted = false
    }

    func checkReturn() {
        guard selectionBegan != nil, model == nil else { return }
        returnCheck?.cancel()
        returnCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self, self.selectionBegan != nil, self.model == nil,
                  self.candidates.isEmpty, UIApplication.shared.applicationState == .active else { return }
            fieldSignal("incomplete")
            self.handoffInterrupted = true
        }
    }
    private var generation = UUID()
    var receive: ((Packet) -> Void)?
    var disconnect: (() -> Void)?
    var reconnectReady: (() -> Void)?

    var status: String { model == nil ? "Choose a watch" : connected ? "Connected" : "Watch offline" }

    init() {
        radio.installRequired = { [weak self] in
            self?.finishHandoff()
            self?.needsConnect = true
        }
        radio.connectionChanged = { [weak self] connected in
            guard let self else { return }
            fieldSignal(connected ? "ready" : "offline")
            if self.connected && !connected { self.resetRadio(); self.disconnect?() }
            let becameReady = !self.connected && connected
            self.connected = connected
            if becameReady { self.reconnectReady?() }
        }
        radio.messageReceived = { [weak self] id, payload in
            guard let self, self.model != nil, self.radio.connected, let peer = Peer(id: id) else { return }
            guard let request = Packet(payload, from: peer) else {
                fieldSignal("requestRejected")
                if peer == .stillcue { self.cameraHint = "Check watch time and version" }
                return
            }
            self.connected = true
            if self.installed[request.peer.id] != true { self.installed[request.peer.id] = true }
            if request.peer == .stillcue { self.sawCameraRequest() }
            fieldSignal("requestAccepted")
            self.receive?(request)
        }
        do {
            if let archived = try PrivateStore.load(.watch) { try pair(archived) }
            else if let pending = try PrivateStore.load(.handoff),
                    let start = try? JSONDecoder().decode(Date.self, from: pending) {
                if (0..<180).contains(Date().timeIntervalSince(start)) { selectionBegan = start }
                else { finishHandoff() }
            }
        } catch { notice = "Unlock your iPhone to reconnect." }
        fieldSignal(model == nil ? "noWatch" : "watchSelected")
    }

    func choose() {
        guard model == nil else { return }
        candidates = []
        notice = nil
        let now = Date()
        returnCheck?.cancel()
        handoffInterrupted = false
        selectionBegan = now
        try? PrivateStore.save(JSONEncoder().encode(now), in: .handoff)
        fieldSignal("choose")
        radio.choose()
    }

    func handleURL(_ url: URL) {
        guard url.scheme?.lowercased() == "fieldpin-ciq", model == nil else { return }
        fieldSignal("callback")
        guard let start = selectionBegan, (0..<180).contains(Date().timeIntervalSince(start)) else {
            fieldSignal("expired")
            if selectionBegan != nil { finishHandoff(); handoffInterrupted = true }
            return
        }
        finishHandoff()
        candidates = radio.candidates(url)
        fieldSignal(candidates.isEmpty ? "emptyList" : "selectionReceived")
        if candidates.isEmpty { handoffInterrupted = true }
    }

    func cancelSelection() { candidates = [] }

    func confirm(_ index: Int) {
        guard candidates.indices.contains(index), let data = radio.archiveCandidate(index) else {
            fieldSignal("archiveFailed")
            candidates = []
            notice = "Couldn’t read this watch. Choose it again in Garmin Connect."
            return
        }
        do {
            try PrivateStore.save(data, in: .watch)
            try pair(data)
            fieldSignal("watchSaved")
            notice = nil
        } catch {
            fieldSignal("saveFailed")
            try? PrivateStore.delete(.watch)
            notice = "Couldn't connect. Try choosing your watch again."
        }
        candidates = []
    }

    private func pair(_ data: Data) throws {
        guard radio.bind(data, applications: WatchProduct.all.map(\.id)) else { throw PrivateStore.Failure.unavailable }
        generation = UUID()
        identity = Data(SHA256.hash(data: data))
        model = radio.model
        let becameReady = !connected && radio.connected
        connected = radio.connected
        if becameReady { reconnectReady?() }
    }

    func forget() {
        do { try PrivateStore.delete(.watch) }
        catch { notice = "Unlock your iPhone to forget this watch."; return }
        try? PrivateStore.delete(.camera)
        disconnect?()
        resetRadio()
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
                guard let self, self.generation == current else { return }
                if peer == .stillcue, !ok {
                    self.stillcueLive = false
                    self.cameraHint = "Watch didn’t receive reply"
                }
                fieldSignal(ok ? "replyDelivered" : "deliveryFailed")
                completion(ok)
            }
        }
    }
}


// A local development build can report these fixed state names over USB.
// Message bodies, account details, device identifiers and sensor data stay out.
func fieldSignal(_ event: StaticString) {
    #if FIELD_RADIO_CHECK
    print("FieldpinRadio-\(event)")
    let log = URL.cachesDirectory.appending(path: "FieldpinRadio.txt")
    let prior = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
    try? Data((String(prior.suffix(768)) + "\(event)\n").utf8)
        .write(to: log, options: [.atomic, .completeFileProtection])
    #endif
}

#if FIELD_RADIO_CHECK
// Count new images drawn by the watch. No pictures, timestamps or identifiers.
@MainActor
func previewReport(frames: Int, milliseconds: Int) {
    guard (1...1200).contains(frames), (3_000...20_000).contains(milliseconds) else { return }
    let log = URL.cachesDirectory.appending(path: "PreviewCounts.txt")
    let prior = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
    try? Data((String(prior.suffix(2_048)) + "\(frames) \(milliseconds)\n").utf8)
        .write(to: log, options: [.atomic, .completeFileProtection])
}
#endif
