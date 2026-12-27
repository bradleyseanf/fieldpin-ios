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
    private var opened = false

    public init(_ trail: Trail, watch: Data, now: Int = Packet.now) throws {
        self.watch = watch
        package = try RoutePackage(trail)
        id = Packet.freshID()
        expires = now + 300
    }

    public mutating func respond(_ packet: Packet, watch: Data, now: Int = Packet.now) -> [String: Any]? {
        guard !complete, packet.peer == .wayloom, self.watch == watch,
              now < expires, now >= expires - 300, packet.timestamp >= now - 20,
              packet.timestamp <= now + 5 else { return nil }
        if packet.operation == "sync", packet.session == 0 {
            opened = true
            sent = 0
            var reply = packet.reply("offer", session: id)
            reply["n"] = count
            reply["bytes"] = package.size
            reply["hash"] = package.digest
            return reply
        }
        guard opened, packet.session == id else { return nil }
        if packet.operation == "part", let i = packet.index, i >= 0, i < count,
           i == sent || i == sent - 1 {
            var reply = packet.reply("part", session: id)
            reply["i"] = i
            reply["data"] = package.pieces[i]
            sent = i + 1
            return reply
        }
        if packet.operation == "done", sent == count {
            complete = true
            return packet.reply("stored", session: id)
        }
        return nil
    }
}
