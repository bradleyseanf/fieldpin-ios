import Foundation

/// A transfer is pull-only. The watch requests each piece and acknowledges
/// storage after it verifies the final length and digest.
public struct RouteOffer {
    public let id: Int
    public let expires: Int
    public private(set) var sent = 0
    public private(set) var complete = false
    public var count: Int { package.pieces.count }
    private let watch: Data
    private let package: RoutePackage
    public var digest: String { package.digest }
    private let peer: Peer
    private let area: Bool
    private var opened = false

    public init(_ trail: Trail, watch: Data, now: Int = Packet.now) throws {
        self.watch = watch
        area = false
        peer = .wayloom
        package = try RoutePackage(trail)
        id = Packet.freshID()
        expires = now + 300
    }

    public init(map: NearbyArea, peer: Peer, watch: Data, names: Bool = false, now: Int = Packet.now) throws {
        guard peer == .wayloom || peer == .wayrun else { throw AreaError.invalid }
        self.watch = watch
        self.peer = peer
        area = true
        package = try RoutePackage(map, names: names)
        id = Packet.freshID()
        expires = now + 300
    }

    public mutating func respond(_ packet: Packet, watch: Data, now: Int = Packet.now) -> [String: Any]? {
        guard !complete, packet.peer == peer, self.watch == watch,
              now < expires, now >= expires - 300, packet.timestamp >= now - 20,
              packet.timestamp <= now + 5 else { return nil }
        if packet.operation == (area ? "area" : "sync"), packet.session == 0 {
            if area && packet.mapDigest == package.digest {
                complete = true
                return packet.reply("current", session: 0)
            }
            opened = true
            sent = 0
            var reply = packet.reply("offer", session: id)
            reply["n"] = count
            reply["bytes"] = package.size
            reply["hash"] = package.digest
            return reply
        }
        guard opened, packet.session == id else { return nil }
        if packet.operation == (area ? "apart" : "part"), let i = packet.index, i >= 0, i < count,
           i == sent || i == sent - 1 {
            var reply = packet.reply("part", session: id)
            reply["i"] = i
            reply["data"] = package.pieces[i]
            sent = i + 1
            return reply
        }
        if packet.operation == (area ? "astored" : "done"), sent == count {
            complete = true
            return packet.reply("stored", session: id)
        }
        return nil
    }
}
