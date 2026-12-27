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
