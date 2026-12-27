import XCTest
@testable import FieldpinKit

final class PacketTests: XCTestCase {
    func testOnlyAssignedApplicationCanRequestPhoto() throws {
        let packet: [String: Any] = ["v": 1, "op": "photo", "sid": 1, "id": 307, "t": 1000]
        XCTAssertNotNil(Packet(packet, from: .stillcue, now: 1001))
        XCTAssertNil(Packet(packet, from: .roomtap, now: 1001))
        XCTAssertNil(Packet(packet, from: .wayloom, now: 1001))
        XCTAssertNil(Packet(packet, from: .stillcue, now: 1210))
    }

    func testStillcueHardwareCommands() throws {
        var gate = SessionGate()
        for (index, op) in ["photo", "flip", "start", "stop", "zoom", "zoom", "zoom"].enumerated() {
            let level = op == "zoom" ? index - 3 : 0
            let raw: [String: Any] = ["v": 1, "op": op, "sid": gate.id, "id": 640 + index, "t": 1000, "x": level]
            let p = try XCTUnwrap(Packet(raw, from: .stillcue, now: 1001))
            XCTAssertTrue(gate.consume(p, now: 1001))
            XCTAssertEqual(p.cameraZoom, op == "zoom" ? level : 1)
            XCTAssertFalse(gate.consume(p, now: 1002))
        }
        for value in [0, 4] {
            let bad: [String: Any] = ["v": 1, "op": "zoom", "sid": gate.id, "id": 618, "t": 1000, "x": value]
            XCTAssertNil(Packet(bad, from: .stillcue, now: 1001))
        }
    }

    func testRejectsBooleansFloatsAndOversizedNumbers() {
        for bad: Any in [true as Any, 1.0, -1, "1", UInt64.max] {
            XCTAssertNil(Packet(["v": bad, "op": "sync", "sid": 1, "id": 1, "t": 1000], from: .wayloom, now: 1000))
        }
    }

    func testOnlyOnceAndWithinWindow() throws {
        var gate = SessionGate()
        let raw: [String: Any] = ["v": 1, "op": "power", "sid": gate.id, "id": 22, "i": 2, "x": 0, "t": 110]
        let packet = try XCTUnwrap(Packet(raw, from: .roomtap, now: 110))
        XCTAssertFalse(gate.consume(packet, now: 130))
        XCTAssertFalse(gate.consume(packet, now: 100))
        XCTAssertTrue(gate.consume(packet, now: 111))
        XCTAssertFalse(gate.consume(packet, now: 112))
        gate = SessionGate()
        XCTAssertFalse(gate.consume(packet, now: 112))
    }
}
