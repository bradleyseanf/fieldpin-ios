import XCTest
@testable import FieldpinKit

final class FinderFeedTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let delta = Data([2, 0, 9, 128, 128, 0, 0])
    private func request(_ op: String = "frame", sid: Int = 41, width: Int = 454,
                         index: Int = 7, ref: Int? = nil, report: Int? = nil) -> Packet? {
        var raw: [AnyHashable: Any] = ["op": op, "sid": sid, "id": 29, "t": 1_800_000_000,
                                       "v": 1, "x": width, "i": index]
        raw["r"] = ref
        raw["q"] = report
        return Packet(raw, from: .stillcue, now: 1_800_000_000)
    }

    func testScreenHandshakeDoesNotAuthorizePixels() throws {
        let sync = try XCTUnwrap(request("sync", sid: 0))
        XCTAssertEqual(FinderFeed.screen(sync, session: 41, now: now), 454)
        XCTAssertNil(FinderFeed(sync, session: 41, now: now))
        for p in [request(sid: 0), request(sid: 55), request(width: 453), request(index: 6), request("photo")] {
            XCTAssertNil(FinderFeed(try XCTUnwrap(p), session: 41, now: now))
        }
        let frame = try XCTUnwrap(request(width: 390))
        XCTAssertNil(FinderFeed(frame, session: 41, now: now.addingTimeInterval(9)))
        XCTAssertNil(FinderFeed(frame, session: 41, now: now.addingTimeInterval(-5)))
        XCTAssertNotNil(FinderFeed(frame, session: 41, now: now))
    }

    func testOnlyCurrentWatchCanAcknowledgeAReference() throws {
        XCTAssertNil(request("sync", sid: 0, ref: 1))
        XCTAssertNil(request(index: 6, ref: 1))
        XCTAssertNil(request("magnify", width: 32, ref: 1))
        XCTAssertNil(request(ref: 0))
        XCTAssertNil(request(ref: 65_536))
        let p = try XCTUnwrap(request(ref: 65_535, report: 2_005_000))
        XCTAssertEqual(p.reference, 65_535)
        XCTAssertEqual(p.previewPaints?.frames, 20)
        var stream = try XCTUnwrap(FinderFeed(p, session: 41, now: now))
        XCTAssertNil(stream.transmit(delta, sample: now, now: now))
    }

    func testRegionalMotionAlsoRequiresExactReferenceOnRenewal() throws {
        let motion = Data([4, 0, 19, 128, 128, 1, 0, 14, 85])
        for ref: Int? in [nil, 11, 19] {
            var feed = try XCTUnwrap(FinderFeed(try XCTUnwrap(request(ref: ref)), session: 41, now: now))
            let reply = feed.transmit(motion, sample: now, now: now)
            if ref == 19 {
                XCTAssertEqual(reply?["jpg"] as? Data, motion)
            } else {
                XCTAssertNil(reply)
                XCTAssertEqual(feed.sent, -1)
            }
        }
    }

    func testGrantSkipsOldSamplesAndEndsWithoutPollingForever() throws {
        var feed = try XCTUnwrap(FinderFeed(try XCTUnwrap(request(ref: 9)), session: 41, now: now))
        XCTAssertNil(feed.transmit(delta, sample: now.addingTimeInterval(-1), now: now))
        XCTAssertNil(feed.transmit(delta, sample: now.addingTimeInterval(1), now: now))
        XCTAssertNil(feed.transmit(Data(count: 2_721), sample: now, now: now))
        XCTAssertNil(feed.transmit(Data([1, 0, 1, 0, 0, 0, 0]), sample: now, now: now))
        let first = try XCTUnwrap(feed.transmit(delta, sample: now, now: now))
        XCTAssertEqual(first["live"] as? Int, 6)
        XCTAssertNil(feed.transmit(delta, sample: now, now: now))
        for i in 1...6 {
            let stamp = now.addingTimeInterval(Double(i) * 0.4)
            let fields = try XCTUnwrap(feed.transmit(delta, sample: stamp, now: stamp))
            XCTAssertEqual(fields["i"] as? Int, i)
            XCTAssertEqual(fields["sid"] as? Int, 41)
            XCTAssertEqual(fields["id"] as? Int, 29)
        }
        XCTAssertFalse(feed.active(at: now.addingTimeInterval(2.5)))
    }

    func testLateBurstEndsEarly() throws {
        var feed = try XCTUnwrap(FinderFeed(try XCTUnwrap(request(ref: 9)), session: 41, now: now))
        XCTAssertNotNil(feed.transmit(delta, sample: now, now: now))
        let late = now.addingTimeInterval(3.4)
        XCTAssertEqual(feed.transmit(delta, sample: late, now: late)?["end"] as? Int, 1)
        XCTAssertFalse(feed.active(at: late))
    }
}
