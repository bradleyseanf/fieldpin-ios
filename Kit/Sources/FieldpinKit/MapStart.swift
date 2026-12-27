// Ephemeral marker for a selected watch while it acquires GPS. No raw
// location, identity, accuracy or track goes into the saved area or WM1.
public struct MapStart: Sendable {
    private let x: Int
    private let y: Int
    private let stamp: Int

    public init?(map: NearbyArea, latitude: Double, longitude: Double, accuracy: Double,
                 stamp: Int, now: Int = Packet.now) {
        guard map.origin.valid, (150...2800).contains(map.radius),
              (-85...85).contains(latitude), (-180...180).contains(longitude),
              (0...250).contains(accuracy), Self.recent(stamp, now) else { return nil }
        let origin = map.origin
        var delta = longitude - Double(origin.lonE6) / 1e6
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        x = Int((delta * origin.longitudeScale / 50).rounded()) * 50
        y = Int(((Double(origin.latE6) / 1e6 - latitude) * Projection.meters / 50).rounded()) * 50
        guard abs(x) <= map.radius, abs(y) <= map.radius else { return nil }
        self.stamp = stamp
    }

    private static func recent(_ stamp: Int, _ now: Int) -> Bool {
        guard (1...Int(Int32.max)).contains(now), stamp > 0 else { return false }
        return (now - 120...now + 5).contains(stamp)
    }

    public func packet(at now: Int = Packet.now) -> [Int]? {
        Self.recent(stamp, now) ? [x, y, stamp] : nil
    }
}

/// Refresh the starting point only for a deliberate visit to Maps or a
/// fresh, explicit request from Wayloom. Radio polling alone cannot start GPS.
public struct MapVisit: Sendable {
    public init() {}

    public private(set) var visible = false
    private var asked = false
    private var last: Int?

    public mutating func show(_ active: Bool) {
        if !active { asked = false }
        visible = active
    }

    public mutating func begin(eligible: Bool, alreadyFresh: Bool, explicit: Bool = false,
                               now: Int = Packet.now) -> Bool {
        guard visible, eligible, !alreadyFresh, !asked || explicit, (1...Int(Int32.max)).contains(now)
        else { return false }
        if let last, now >= last, now - last < 30 { return false }
        last = now
        asked = true
        return true
    }
}
