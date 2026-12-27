import Foundation
import FieldpinKit

@MainActor
private final class Fixture {
    let name: String
    let model = CameraModel()
    let link = WatchLink()
    var engine: CaptureEngine { model.engine }
    private(set) var session = 0
    private var nextID = 1

    init(_ name: String) {
        self.name = name
        PrivateStore.data = nil
    }

    func check(_ success: Bool, _ reason: String, line: UInt = #line) {
        guard success else {
            print("FAIL \(name) line \(line) — \(reason)")
            exit(1)
        }
    }

    func expect(_ actions: [String], _ phase: CameraModel.Phase, line: UInt = #line) {
        check(engine.actions == actions && model.phase == phase,
              "expected \(actions) \(phase), got \(engine.actions) \(model.phase)", line: line)
    }

    func open(withWatch: Bool = true) async {
        UIApplication.shared.applicationState = .active
        link.connected = true
        model.selectWatch(link.identity)
        model.open(watch: withWatch ? link.identity : nil)
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while model.phase == .opening {
            check(ContinuousClock.now < deadline, "timed out opening the camera")
            await Task.yield()
        }
        check(model.phase == .ready, "camera unavailable")
        if withWatch { reconnect() }
    }

    func disconnect() {
        link.connected = false
        model.connectionLost()
    }

    func reconnect() {
        link.connected = true
        session = send("sync", session: 0)
        check(session > 0, "watch handshake failed")
    }

    @discardableResult
    func send(_ operation: String, session override: Int? = nil, id: Int? = nil) -> Int {
        defer { nextID += 1 }
        var fields: [AnyHashable: Any] = ["id": id ?? nextID, "sid": override ?? session,
                                          "v": 1, "op": operation, "t": Packet.now]
        if operation == "magnify" { fields["x"] = 20 }
        guard let packet = Packet(fields, from: .stillcue) else { fatalError("Invalid test request") }
        let previous = link.replies.count
        model.handle(packet, link: link)
        check(link.replies.count == previous + 1, "expected one reply for \(operation)")
        return link.replies.last?["sid"] as? Int ?? -1
    }

    func finish() {
        engine.emit(.saving)
        engine.emit(.saved)
        check(model.phase == .ready, "save did not return to ready")
    }
}

@main @MainActor
private struct MovieTests {
    enum Origin: CaseIterable { case watch, phoneWithWatch, phoneOnly }
    enum Loss: CaseIterable { case beforeStartCallback, afterStartCallback, duringSave }
    static var passed = 0

    static func scenario(_ name: String, withWatch: Bool = true, _ body: (Fixture) async -> Void) async {
        let test = Fixture(name)
        await test.open(withWatch: withWatch)
        await body(test)
        test.model.close()
        test.check(!UIApplication.shared.isIdleTimerDisabled, "idle timer still disabled")
        passed += 1
        print("PASS \(name)")
    }

    static func disconnect(_ test: Fixture, origin: Origin, loss: Loss) {
        if origin == .watch { test.send("start") }
        else { test.check(test.model.perform("start"), "local start rejected") }
        test.expect(["start"], .busy)

        if loss == .beforeStartCallback {
            test.disconnect()
            test.disconnect()
            test.expect(["start"], .busy)
            if origin != .phoneOnly { test.reconnect() }
        }
        test.engine.emit(.recording)
        if loss == .afterStartCallback {
            test.expect(["start"], .video)
            test.disconnect()
            test.disconnect()
        }
        if origin != .watch || loss == .duringSave {
            test.expect(["start"], .video)
            test.check(test.model.perform("stop"), "local stop rejected")
        }
        test.expect(["start", "stop"], .busy)
        test.disconnect()
        test.engine.emit(.saving)
        test.disconnect()
        test.expect(["start", "stop"], .busy)
        test.engine.emit(.saved)
        test.expect(["start", "stop"], .ready)
    }

    static func main() async {
        for origin in Origin.allCases {
            for loss in Loss.allCases {
                await scenario("\(origin) \(loss)", withWatch: origin != .phoneOnly) { test in
                    disconnect(test, origin: origin, loss: loss)
                }
            }
        }
        await scenario("failed remote start followed by a local movie") { test in
            test.send("start")
            test.disconnect()
            test.engine.emit(.error("Start failed"))
            test.expect(["start"], .ready)
            test.check(test.model.perform("start"), "local start rejected")
            test.engine.emit(.recording)
            test.disconnect()
            test.expect(["start", "start"], .video)
        }
        await scenario("retired camera callback during a new start") { test in
            test.send("start")
            test.disconnect()
            test.model.close()
            await test.open()
            test.check(test.model.perform("start"), "local start rejected")
            test.engine.emit(.recording, from: 0)
            test.expect(["start", "start"], .busy)
            test.engine.emit(.recording)
            test.disconnect()
            test.expect(["start", "start"], .video)
        }
        await scenario("stale session and busy requests cannot claim a local movie") { test in
            let old = test.session
            test.disconnect()
            test.reconnect()
            test.send("start", session: old)
            test.expect([], .ready)
            test.check(test.model.perform("start"), "local start rejected")
            test.send("start")
            test.engine.emit(.recording)
            test.disconnect()
            test.expect(["start"], .video)
        }
        await scenario("duplicate start, zoom and stop after reconnect") { test in
            test.send("start", id: 52)
            test.send("start", id: 52)
            test.engine.emit(.recording)
            test.send("magnify")
            test.disconnect()
            test.expect(["start", "stop"], .busy)
            test.finish()
            test.reconnect()
            test.send("start")
            test.engine.emit(.recording)
            test.send("stop")
            test.disconnect()
            test.expect(["start", "stop", "start", "stop"], .busy)
            test.finish()
        }
        await scenario("inactive phone closes a disconnected start") { test in
            test.send("start")
            test.disconnect()
            UIApplication.shared.applicationState = .inactive
            test.engine.emit(.recording)
            test.expect(["start"], .off)
            test.check(test.engine.closed == 1, "camera session still open")
        }
        await scenario("phone-only camera declines a watch start", withWatch: false) { test in
            test.check(test.send("start") == 0, "phone-only camera granted a watch session")
            test.expect([], .ready)
        }
        print("\(passed) movie lifecycle scenarios passed.")
    }
}
