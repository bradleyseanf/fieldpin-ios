import Accelerate
import FieldpinKit
import Foundation

func fieldSignal(_ event: StaticString) {}

@MainActor
final class WatchLink {
    var connected = true
    var packets = [[String: Any]]()
    var pending: ((Bool) -> Void)?
    var image: Data { packets.last!["jpg"] as! Data }
    var reference: Int { Int(image[1]) * 256 + Int(image[2]) }

    func send(_ fields: [String: Any], to peer: Peer, transient: Bool,
              completion: @escaping (Bool) -> Void) {
        precondition(pending == nil, "Two outstanding previews")
        precondition(peer == .stillcue && transient)
        packets.append(fields)
        pending = completion
    }

    func finish(_ delivered: Bool = true) {
        let callback = pending!
        pending = nil
        callback(delivered)
    }
}

@main @MainActor
struct Checks {
    static func shot(_ value: UInt8) -> FinderShot {
        var y = [UInt8](repeating: value, count: 400 * 400)
        var uv = [UInt8](repeating: 128, count: 400 * 200)
        return y.withUnsafeMutableBytes { light in
            uv.withUnsafeMutableBytes { color in
                FinderShot(light: vImage_Buffer(data: light.baseAddress, height: 400, width: 400, rowBytes: 400),
                           color: vImage_Buffer(data: color.baseAddress, height: 200, width: 200, rowBytes: 400),
                           video: false, hd: true, display: 390)!
            }
        }
    }

    static let still = shot(120)

    static func request(_ finder: FinderLink, _ radio: WatchLink, id: Int, ref: Int?, expired: Bool = false) {
        let issued = Date().addingTimeInterval(expired ? -5 : 0)
        var fields: [AnyHashable: Any] = ["v": 1, "op": "frame", "id": id, "sid": 48, "i": 7,
                                         "x": 390, "t": Int(issued.timeIntervalSince1970)]
        if let ref { fields["r"] = ref }
        let packet = Packet(fields, from: .stillcue)!
        let stream = FinderFeed(packet, session: 48, now: issued)!
        finder.retire(preserving: 390)
        finder.warm(390)
        finder.add(still, at: Date())
        finder.start(stream, headers: packet.reply("camera", session: 48), on: radio) { radio.connected }
    }

    static func renewals() async {
        let f = FinderLink(), r = WatchLink()
        request(f, r, id: 101, ref: nil)
        await f.settle()
        precondition(r.image.first == 3 && r.reference == 1)
        let late = r.pending!
        request(f, r, id: 102, ref: nil)
        request(f, r, id: 103, ref: 1)
        precondition(f.encoderIdle && r.packets.count == 1, "Renewal started before completion")
        r.finish(false)
        await f.settle()
        precondition(r.packets.count == 2 && r.packets.last?["id"] as? Int == 103)
        precondition(r.image.first == 2 && r.reference == 1, "Newest exact acknowledgement wins")
        late(true)
        f.add(still, at: Date())
        precondition(f.encoderIdle && r.pending != nil, "Duplicate callback released a newer transfer")
        request(f, r, id: 104, ref: 2, expired: true)
        r.finish()
        await f.settle()
        precondition(r.packets.count == 2 && f.committedSerial == 2, "Expired renewal sent pixels")
        request(f, r, id: 105, ref: 1)
        await f.settle()
        precondition(r.image.first == 3 && r.packets.count == 3, "Stale reference needs a key")

        // Deliver the timeout event explicitly. Real elapsed times are measured separately.
        let timeout = f.timeoutEvent()
        let missing = r.pending!
        r.pending = nil
        request(f, r, id: 106, ref: f.committedSerial)
        timeout()
        await f.settle()
        precondition(r.packets.count == 4 && r.packets.last?["id"] as? Int == 106)
        missing(false)
        request(f, r, id: 107, ref: f.committedSerial)
        precondition(f.encoderIdle, "Late callback unlocked a newer transfer")
        r.connected = false
        r.finish()
        await f.settle()
        precondition(r.packets.count == 4 && f.display == nil, "Lost permission must stop preview")
    }

    static func idleFrames() async {
        let f = FinderLink(), r = WatchLink()
        var reference: Int?
        for id in 200..<232 {
            request(f, r, id: id, ref: reference)
            await f.settle()
            precondition(r.packets.last?["id"] as? Int == id, "Grant opening was suppressed")
            reference = f.committedSerial
            r.finish()
            if r.image.count == 7 { break }
        }
        precondition(r.image.count == 7, "Synthetic canvas never finished refining")
        let count = r.packets.count, serial = f.committedSerial
        f.holdHeartbeat()
        f.add(still, at: Date())
        await f.settle()
        precondition(f.heartbeatDeferred && f.committedSerial == serial && r.packets.count == count)
        f.add(shot(42), at: Date())
        await f.settle()
        precondition(!f.heartbeatDeferred && r.image.count > 7 && r.packets.count == count + 1)
        precondition(f.committedSerial == serial + 1 && r.packets.last?["i"] as? Int == 1,
                     "A skipped packet consumed a serial or grant index")
        f.retire()
        r.finish()
        await f.settle()
        precondition(r.packets.count == count + 1 && f.display == nil)
    }

    static func main() async {
        await renewals()
        await idleFrames()
        print("FinderLink renewals, deadlines, late callbacks, privacy and idle frames passed")
    }
}
