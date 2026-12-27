import Foundation

/// One bounded grant from the selected watch. The opening image may reuse
/// a prior canvas only if the watch acknowledged exactly that reference.
public struct FinderFeed: Sendable {
    public static let limit = 6
    public static let probe = Data([0, 19, 127, 128, 255])
    public let session: Int
    public let request: Int
    public let display: Int
    public let reference: Int?
    public private(set) var sent = -1
    private let start: Date
    private var latest: Date?

    public static func screen(_ packet: Packet, session: Int, now: Date = Date()) -> Int? {
        guard packet.peer == .stillcue, packet.index == 7, session > 0,
              let width = packet.value, width == 390 || width == 454,
              (packet.operation == "sync" && packet.session == 0) ||
              (packet.operation == "frame" && packet.session == session),
              (-4...8).contains(now.timeIntervalSince1970 - Double(packet.timestamp)) else { return nil }
        return width
    }

    public init?(_ packet: Packet, session: Int, now: Date = Date()) {
        guard packet.operation == "frame", let display = Self.screen(packet, session: session, now: now) else {
            return nil
        }
        self.session = session
        request = packet.id
        self.display = display
        reference = packet.reference
        start = now
    }

    public func active(at now: Date) -> Bool {
        sent < Self.limit && (0..<3.8).contains(now.timeIntervalSince(start))
    }

    public func accepts(_ sample: Date, at now: Date) -> Bool {
        active(at: now) && sample > (latest ?? .distantPast) && (0..<0.8).contains(now.timeIntervalSince(sample))
    }

    /// Returned fields either augment the initial camera reply or form a
    /// standalone follow-up. No canvas or images are stored outside the app.
    public mutating func transmit(_ bytes: Data, sample: Date, now: Date = Date()) -> [String: Any]? {
        guard accepts(sample, at: now), (7...FinderCanvas.limit).contains(bytes.count),
              bytes.startIndex == 0, bytes[0] == 2 || bytes[0] == 3 || bytes[0] == 4,
              bytes[1] != 0 || bytes[2] != 0 else { return nil }
        if bytes[0] != 3 && sent < 0 {
            guard Int(bytes[1]) * 256 + Int(bytes[2]) == reference else { return nil }
        }
        latest = sample
        sent += 1
        let timestamp = Int(now.timeIntervalSince1970)
        if sent == 0 {
            return ["jpg": bytes, "live": Self.limit, "t": timestamp]
        }
        var fields: [String: Any] = ["op": "jpg", "id": request, "sid": session, "i": sent,
                                     "v": 1, "t": timestamp, "jpg": bytes]
        if now.timeIntervalSince(start) > 3.2 {
            sent = Self.limit
            fields["end"] = 1
        }
        return fields
    }
}
