import Foundation
import CoreFoundation

public enum Peer: String, CaseIterable, Sendable {
    case stillcue = "4b49239d-cb14-4af3-9b8d-53c1df0851e1"
    case wayloom = "f6acd6aa-7109-40ed-95d3-a8f639cad777"
    case wayrun = "615fdd93-5d2c-429d-a377-ec0290d24fef"
    case roomtap = "af492ae4-889a-4ff0-bc31-e5b83201d99b"

    public var id: UUID { UUID(uuidString: rawValue)! }
    public init?(id: UUID) { self.init(rawValue: id.uuidString.lowercased()) }
}

/// A small, closed set of requests. Cap the types and range before using
/// anything received from the radio. All numeric fields fit in Monkey C Number.
public struct Packet {
    public static var now: Int { Int(Date().timeIntervalSince1970) }
    public static func freshID() -> Int { .random(in: 1...1_073_741_823) }

    public let peer: Peer
    public let operation: String
    public let id: Int
    public let timestamp: Int
    public let session: Int
    public let index: Int?
    public let value: Int?
    public let mapDigest: String?
    public let reference: Int?
    public let previewPaints: (frames: Int, milliseconds: Int)?

    public init?(_ raw: [AnyHashable: Any], from peer: Peer, now: Int = Packet.now) {
        guard raw.count <= (raw["r"] == nil ? 8 : 9), Self.integer(raw["v"]) == 1,
              let op = raw["op"] as? String, op.utf8.count <= 12,
              let id = Self.integer(raw["id"]), id > 0,
              let t = Self.integer(raw["t"]), abs(t - now) <= 60,
              let sid = Self.integer(raw["sid"]), sid >= 0 else { return nil }
        let index = Self.integer(raw["i"])
        let value = Self.integer(raw["x"])
        var digest: String?
        switch (peer, op) {
        case (.wayloom, "area"), (.wayrun, "area"):
            guard sid == 0 else { return nil }
            if raw["hash"] != nil {
                guard let value = raw["hash"] as? String, value.utf8.count == 44,
                      let hash = Data(base64Encoded: value), hash.count == 32 else { return nil }
                digest = value
            }
        case (.wayloom, "apart"), (.wayrun, "apart"):
            guard sid > 0, let index, (0..<27).contains(index) else { return nil }
        case (.wayloom, "astored"), (.wayrun, "astored"):
            guard sid > 0 else { return nil }
        case (.stillcue, "sync"), (.roomtap, "sync"), (.wayloom, "sync"): break
        case (.stillcue, "magnify"): guard let value, (1...100).contains(value) else { return nil }
        case (.stillcue, "zoom"): guard let value, (1...3).contains(value) else { return nil }
        case (.stillcue, "frame"), (.stillcue, "photo"), (.stillcue, "start"),
             (.stillcue, "stop"), (.stillcue, "flip"): break
        case (.roomtap, "power"):
            guard let index, (0..<8).contains(index), value == 1 || value == 0 else { return nil }
        case (.roomtap, "level"):
            guard let index, (0..<8).contains(index), let value, (1...100).contains(value) else { return nil }
        case (.roomtap, "color"):
            guard let index, (0..<8).contains(index), let value, LightColor(packed: value) != nil else { return nil }
        case (.wayloom, "part"):
            guard let index, (0..<32).contains(index) else { return nil }
        case (.wayloom, "done"): break
        default: return nil
        }
        if raw["r"] != nil {
            guard peer == .stillcue, op == "frame", sid > 0, index == 7,
                  value == 390 || value == 454, let ack = Self.integer(raw["r"]),
                  (1...65_535).contains(ack), raw.count < 9 || raw["q"] != nil else { return nil }
            reference = ack
        } else { reference = nil }
        if raw["q"] != nil {
            guard peer == .stillcue, op == "frame", sid > 0, let packed = Self.integer(raw["q"]),
                  (1...1200).contains(packed / 100_000),
                  (3_000...20_000).contains(packed % 100_000) else { return nil }
            previewPaints = (packed / 100_000, packed % 100_000)
        } else { previewPaints = nil }
        self.mapDigest = digest
        self.peer = peer
        self.id = id
        self.timestamp = t
        self.session = sid
        self.operation = op
        self.index = index
        self.value = value
    }

    /// Stillcue v1 sends x=0 with shutter, lens and recording requests.
    /// Only a zoom request can change the magnification.
    public var cameraZoom: Int {
        guard peer == .stillcue, operation == "zoom", let value else { return 1 }
        return value
    }

    public var zoomTenths: Int? {
        guard peer == .stillcue else { return nil }
        if operation == "magnify" { return value }
        return operation == "zoom" ? cameraZoom * 10 : nil
    }

    public var homeChange: HomeChange? {
        guard peer == .roomtap, let value else { return nil }
        switch operation {
        case "power": return .power(value == 1)
        case "level": return .brightness(value)
        case "color": return LightColor(packed: value).map(HomeChange.color)
        default: return nil
        }
    }

    static func integer(_ raw: Any?) -> Int? {
        guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              "csilqCSILQ".contains(String(cString: n.objCType)),
              n.int64Value >= 0, n.int64Value <= Int32.max, n.doubleValue == Double(n.int64Value)
        else { return nil }
        return n.intValue
    }

    public func reply(_ op: String, session: Int) -> [String: Any] {
        ["op": op, "v": 1, "sid": session, "t": Self.now, "id": id]
    }
}

/// Requests that change a device require both a current session and a fresh,
/// non-repeated request. A Bluetooth retry must never take a second photograph.
public struct SessionGate {
    public private(set) var id: Int
    private var accepted: [Int: Int] = [:]

    public init() { self.id = Packet.freshID() }

    public mutating func consume(_ packet: Packet, now: Int = Packet.now) -> Bool {
        guard packet.session == id, packet.timestamp <= now + 3, now - packet.timestamp <= 12 else {
            return false
        }
        accepted = accepted.filter { $0.value >= now - 15 }
        guard accepted.count < 64, accepted[packet.id] == nil else { return false }
        accepted[packet.id] = now
        return true
    }
}
