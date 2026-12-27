import Foundation

/// Every burst starts with a complete image. One request grants a short burst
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
        if (2...6).contains(packet.index ?? -1) && side == 192 { return .jpeg }
        if (packet.index == nil || packet.index == 1) && [24, 32, 48].contains(side) { return .rgb }
        return nil
    }

    public static let additionalFrames = 3
    public static let lifetime: TimeInterval = 3
    public var native: Bool { side == 192 }
    public var limit: Int { native ? 6 : Self.additionalFrames }
    public var key: String { native ? "jpg" : "rgb" }
    private var duration: TimeInterval { native ? 3.8 : Self.lifetime }
    /// i=2 full images, i=3 region updates, i=4 text plus a byte-array
    /// probe, i=5 binary images after the watch validates that probe.
    /// i=6 allows two recent exposures or one larger, detailed scan.
    public let smooth: Bool
    public let regions: Bool
    public let binary: Bool
    public var probe: Data? { checking ? Data([0, 19, 127, 128, 255]) : nil }
    private let checking: Bool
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
        self.regions = (3...6).contains(packet.index ?? -1) && side == 192
        self.smooth = packet.index == 6 && side == 192
        self.binary = (5...6).contains(packet.index ?? -1) && side == 192
        self.checking = packet.index == 4 && side == 192
        self.request = packet.id
        self.session = session
        self.side = side
        self.started = now
        self.lastSample = sample
    }

    public func active(at now: Date) -> Bool {
        sent < limit && (0..<duration).contains(now.timeIntervalSince(started))
    }

    static func validUpdate(_ data: Data, after index: Int) -> Bool {
        guard data.startIndex == 0, data.count >= 71, data[0] == 1, data[1] <= index, data[1] < 6,
              ViewfinderJPEG.sides.contains(Int(data[2])), data[2] >= 96 else { return false }
        let count = Int(data[3]), grid = Int(data[2]) / 16
        let atlas = count <= 16 ? 64 : count <= 25 ? 80 : 96
        guard (1...min(36, grid * grid / 2)).contains(count),
              data.count >= 6 + count + atlas * atlas / 64, Int(data[4 + count]) == atlas,
              (13...78).contains(data[5 + count]) else { return false }
        var last = -1
        for tile in data[4..<(4 + count)] {
            guard Int(tile) > last, Int(tile) < grid * grid else { return false }
            last = Int(tile)
        }
        return true
    }

    public func acceptsEarlier(_ earlier: Date, sample: Date) -> Bool {
        smooth && earlier > lastSample && (0.055...0.190).contains(sample.timeIntervalSince(earlier))
    }

    public mutating func next(sample: Date, bytes: String, earlier: (Date, Data)? = nil,
                              now: Date = Date()) -> [String: Any]? {
        guard active(at: now), sample > lastSample, (0..<1).contains(now.timeIntervalSince(sample)) else { return nil }
        var payload: Any = bytes
        var companion: Data?
        if native {
            let max = smooth ? ViewfinderJPEG.maxDetailBytes : ViewfinderJPEG.maxBytes
            guard (88...(4 * ((max + 2) / 3))).contains(bytes.utf8.count), let raw = Data(base64Encoded: bytes),
                  raw.count >= 66, raw.count <= max else { return nil }
            if let (time, lead) = earlier, acceptsEarlier(time, sample: sample), lead != raw,
               lead.startIndex == 0, (66...ViewfinderJPEG.maxBytes).contains(lead.count),
               raw.count + lead.count <= 2 * ViewfinderJPEG.maxBytes,
               ViewfinderJPEG.sides.contains(Int(lead[0])), (13...78).contains(lead[1]) {
                companion = lead
            }
            if binary { payload = raw }
            if raw[0] == 1 {
                guard regions, raw.count <= ViewfinderJPEG.maxBytes, Self.validUpdate(raw, after: sent) else { return nil }
            } else {
                guard ViewfinderJPEG.sides.contains(Int(raw[0])), (13...78).contains(raw[1]) else { return nil }
            }
        } else if bytes.utf8.count != 4 * ((side * side / 2 + 2) / 3) { return nil }
        lastSample = sample
        sent += 1
        var message: [String: Any] = ["op": key, "v": 1, "id": request, "sid": session, "i": sent,
                                      "t": Int(now.timeIntervalSince1970), key: payload]
        if let companion { message["prev"] = companion }
        if native && now.timeIntervalSince(started) > duration - 0.6 {
            sent = limit
            message["end"] = 1
        }
        return message
    }
}
