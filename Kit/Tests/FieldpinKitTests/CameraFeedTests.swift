import Foundation
import XCTest
@testable import FieldpinKit

final class CameraFeedTests: XCTestCase {
    let instant = Date(timeIntervalSince1970: 50_000)
    func request(side: Int = 32, live: Int = 1) throws -> Packet {
        try XCTUnwrap(Packet(["v": 1, "op": "frame", "i": live, "x": side, "sid": 44, "id": 77, "t": 50_000],
                             from: .stillcue, now: 50_000))
    }

    func testWarmupAndFirstFrameUseTheSameCodec() throws {
        let sync = try XCTUnwrap(Packet(["v": 1, "op": "sync", "sid": 0, "id": 70, "t": 50_000],
                                        from: .stillcue, now: 50_000))
        XCTAssertEqual(CameraFeed.requestedFormat(sync, session: 44), .jpeg)
        XCTAssertNil(CameraFeed(packet: sync, session: 44, sample: instant, now: instant))
        let native = try request(side: 192, live: 2)
        XCTAssertEqual(CameraFeed.requestedFormat(native, session: 44), .jpeg)
        XCTAssertNil(CameraFeed.requestedFormat(native, session: 43))
        XCTAssertEqual(try CameraFeed.requestedFormat(request(), session: 44), .rgb)
        XCTAssertNil(try CameraFeed.requestedFormat(request(side: 192), session: 44))
        XCTAssertNil(try CameraFeed.requestedFormat(request(side: 32, live: 2), session: 44))
    }

    func testFeedRequiresOptInAndMatchingSession() throws {
        for key in [0, 33] {
            XCTAssertNil(CameraFeed(packet: try request(), session: key, sample: instant, now: instant))
        }
        XCTAssertNil(CameraFeed(packet: try request(live: 0), session: 44, sample: instant, now: instant))
        XCTAssertNil(CameraFeed(packet: try request(), session: 44, sample: instant, now: instant.addingTimeInterval(2)))
    }

    func testBurstNeverReusesAPhotoOrQueuesPastExpiry() throws {
        for side in [24, 32, 48] {
            var feed = try XCTUnwrap(CameraFeed(packet: request(side: side), session: 44, sample: instant, now: instant))
            let encoded = Data(repeating: 71, count: side * side / 2).base64EncodedString()
            XCTAssertNil(feed.next(sample: instant, bytes: encoded, now: instant))
            for i in 1...3 {
                let next = instant.addingTimeInterval(0.3 * Double(i))
                XCTAssertNil(feed.next(sample: next, bytes: "bad", now: next))
                let packet = try XCTUnwrap(feed.next(sample: next, bytes: encoded, now: next))
                XCTAssertEqual(packet["i"] as? Int, i)
                XCTAssertEqual(packet["id"] as? Int, 77)
                XCTAssertEqual(packet["sid"] as? Int, 44)
                XCTAssertNil(feed.next(sample: next, bytes: encoded, now: next))
            }
            let end = instant.addingTimeInterval(1.5)
            XCTAssertNil(feed.next(sample: end, bytes: encoded, now: end))
            let timed = try XCTUnwrap(CameraFeed(packet: request(side: side), session: 44, sample: instant, now: instant))
            XCTAssertFalse(timed.active(at: instant.addingTimeInterval(3.1)))
            XCTAssertFalse(timed.active(at: instant.addingTimeInterval(-1)))
        }
    }
}
