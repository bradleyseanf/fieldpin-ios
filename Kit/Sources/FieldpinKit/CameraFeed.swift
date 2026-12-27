import Foundation

/// Every update is decodable in isolation. One request grants a short burst
/// for one camera session. A control event supersedes the current burst.
public struct CameraFeed: Sendable {
    public enum Format: Sendable {
        case jpeg, rgb
    }

    /// A handshake can warm the encoder but cannot authorize any pixels.
    /// Starting in RGB while advertising JPEG would leave an RGB frame ready
    /// for the first JPEG request and make the two peers alternate formats.
    public static func requestedFormat(_ packet: Packet, session: Int) -> Format? {
        guard packet.peer == .stillcue, session > 0 else { return nil }
        if packet.operation == "sync" { return .jpeg }
        guard packet.operation == "frame", packet.session == session, let side = packet.value else { return nil }
        if packet.index == 2 && side == 192 { return .jpeg }
        if (packet.index == nil || packet.index == 1) && [24, 32, 48].contains(side) { return .rgb }
        return nil
    }

    public static let additionalFrames = 3
    public static let lifetime: TimeInterval = 3
    public var native: Bool { side == 192 }
    public var limit: Int { native ? 6 : Self.additionalFrames }
    public var key: String { native ? "jpg" : "rgb" }
    private var duration: TimeInterval { native ? 3.8 : Self.lifetime }
    public let request: Int
    public let session: Int
    public let side: Int
    public let started: Date
    public private(set) var sent = 0
    private var lastSample: Date

    public init?(packet: Packet, session: Int, sample: Date, now: Date = Date()) {
        guard packet.operation == "frame", let side = packet.value, packet.index != nil,
              Self.requestedFormat(packet, session: session) != nil,
              (0..<1).contains(now.timeIntervalSince(sample)),
              abs(packet.timestamp - Int(now.timeIntervalSince1970)) <= 8 else { return nil }
        self.request = packet.id
        self.session = session
        self.side = side
        self.started = now
        self.lastSample = sample
    }

    public func active(at now: Date) -> Bool {
        sent < limit && (0..<duration).contains(now.timeIntervalSince(started))
    }

    public mutating func next(sample: Date, bytes: String, now: Date = Date()) -> [String: Any]? {
        guard active(at: now), sample > lastSample, (0..<1).contains(now.timeIntervalSince(sample)) else { return nil }
        if native {
            guard (88...1856).contains(bytes.utf8.count), let raw = Data(base64Encoded: bytes),
                  raw.count >= 66, raw.count <= ViewfinderJPEG.maxBytes,
                  ViewfinderJPEG.sides.contains(Int(raw[0])), (13...78).contains(raw[1]) else { return nil }
        } else if bytes.utf8.count != 4 * ((side * side / 2 + 2) / 3) { return nil }
        lastSample = sample
        sent += 1
        var message: [String: Any] = ["op": key, "v": 1, "id": request, "sid": session, "i": sent,
                                      "t": Int(now.timeIntervalSince1970), key: bytes]
        if native && now.timeIntervalSince(started) > duration - 0.6 {
            sent = limit
            message["end"] = 1
        }
        return message
    }
}
