import XCTest
@testable import FieldpinKit

final class ZoomTests: XCTestCase {
    func testMainCameraAndVirtualLenses() {
        let virtual = ZoomScale(minimum: 1, maximum: 48, current: 2, multiplier: 0.5)
        XCTAssertEqual(virtual.low, 5)
        XCTAssertEqual(virtual.current, 10)
        XCTAssertEqual(virtual.high, 100)
        XCTAssertEqual(virtual.hardware(5), 1)
        XCTAssertEqual(virtual.hardware(17), 3.4, accuracy: 0.001)
        XCTAssertEqual(virtual.hardware(240), 20)
        let front = ZoomScale(minimum: 1, maximum: 2.35, current: 1, multiplier: 1)
        XCTAssertEqual(front.low, 10)
        XCTAssertEqual(front.high, 23)
        XCTAssertEqual(front.hardware(5), 1)
        XCTAssertEqual(front.hardware(87), 2.3, accuracy: 0.001)
    }

    func testContinuousAndLegacyControl() throws {
        for n in 5...100 {
            let message: [String: Any] = ["op": "magnify", "x": n, "t": 330, "id": n, "v": 1, "sid": 441]
            let packet = try XCTUnwrap(Packet(message, from: .stillcue, now: 330))
            XCTAssertEqual(packet.zoomTenths, n)
            XCTAssertNil(Packet(message, from: .roomtap, now: 330))
        }
        let old: [String: Any] = ["op": "zoom", "x": 2, "t": 333, "id": 26, "v": 1, "sid": 2]
        XCTAssertEqual(Packet(old, from: .stillcue, now: 333)?.zoomTenths, 20)
    }
}
