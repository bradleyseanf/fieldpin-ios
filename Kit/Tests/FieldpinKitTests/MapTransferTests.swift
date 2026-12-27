import XCTest
@testable import FieldpinKit

final class MapTransferTests: XCTestCase {
    private let recipient = Data(repeating: 7, count: 32)
    private let timestamp = 100_000
    private let fixtureHash = "M6tkr+ItYOB6PAGeevpw4cXs1IHlMJscidEE1s6GLFE="
    // Same fixture as the Monkey C data field and watch app tests.
    private let encoded = "V00BAD1TbgLndZf7NAcBAAICY2RxcTKWcUCWcQ=="

    private func fixture(lines: Int = 1) throws -> NearbyArea {
        let location = try AreaGrid(latitude: 40.785496, longitude: -73.962078)
        let street = MapLine(kind: .street, points: [
            GridPoint(x: -924, y: -462), GridPoint(x: -896, y: -462)
        ])
        return NearbyArea(origin: location.origin, radius: location.radius, lines: Array(repeating: street, count: lines))
    }

    private func packet(_ peer: Peer, _ op: String, _ sid: Int = 0, index: Int? = nil, hash: String? = nil,
                        age: Int = 0) throws -> Packet {
        var data: [AnyHashable: Any] = ["v": 1, "op": op, "id": 18, "t": timestamp - age, "sid": sid]
        data["hash"] = hash
        data["i"] = index
        return try XCTUnwrap(Packet(data, from: peer, now: timestamp))
    }

    func testNoLocationUpdatesOffScreenOrOnBackgroundPolls() {
        var request = MapVisit()
        XCTAssertFalse(request.begin(eligible: true, alreadyFresh: false, explicit: true, now: 1))
        request.show(true)
        XCTAssertFalse(request.begin(eligible: false, alreadyFresh: false, now: 2))
        XCTAssertFalse(request.begin(eligible: true, alreadyFresh: true, now: 3))
        XCTAssertTrue(request.begin(eligible: true, alreadyFresh: false, now: 4))
        XCTAssertFalse(request.begin(eligible: true, alreadyFresh: false, explicit: true, now: 5))
        XCTAssertFalse(request.begin(eligible: true, alreadyFresh: false, now: 200))
        XCTAssertTrue(request.begin(eligible: true, alreadyFresh: false, explicit: true, now: 201))
        request.show(false)
        XCTAssertFalse(request.begin(eligible: true, alreadyFresh: false, now: 500))
        request.show(true)
        XCTAssertTrue(request.begin(eligible: true, alreadyFresh: false, now: 501))
    }

    func testStartMarkerIsCoarseShortLivedAndSeparateFromStreets() throws {
        let area = try fixture()
        let before = try area.encoded()
        func pin(_ offset: Int, accuracy: Double = 30, longitude: Double = -73.962078) -> MapStart? {
            MapStart(map: area, latitude: 40.785496, longitude: longitude, accuracy: accuracy,
                     stamp: timestamp + offset, now: timestamp)
        }
        let marker = try XCTUnwrap(pin(0))
        XCTAssertEqual(marker.packet(at: timestamp), [-200, -100, timestamp])
        XCTAssertEqual(marker.packet(at: timestamp + 120), [-200, -100, timestamp])
        XCTAssertNil(marker.packet(at: timestamp + 121))
        XCTAssertNil(pin(-121))
        XCTAssertNil(pin(6))
        XCTAssertNil(pin(0, accuracy: -1))
        XCTAssertNil(pin(0, accuracy: 251))
        XCTAssertNil(pin(0, accuracy: .nan))
        XCTAssertNil(pin(0, longitude: .infinity))
        XCTAssertNil(pin(0, longitude: 0))
        XCTAssertEqual(try area.encoded(), before)
    }

    func testMarkerAtDateLine() throws {
        let area = NearbyArea(origin: Projection(latE6: 0, lonE6: 179_999_800),
                              radius: 1800, lines: try fixture().lines)
        let marker = try XCTUnwrap(MapStart(map: area, latitude: 0, longitude: -179.9998,
                                            accuracy: 15, stamp: timestamp, now: timestamp))
        XCTAssertEqual(marker.packet(at: timestamp), [50, 0, timestamp])
    }

    func testBothWatchProductsDecodeIdenticalStreets() throws {
        let map = try fixture()
        XCTAssertEqual(try map.encoded().base64EncodedString(), encoded)
        for peer in [Peer.wayloom, .wayrun] {
            var job = try RouteOffer(map: map, peer: peer, watch: recipient, now: timestamp)
            let offer = try job.respond(packet(peer, "area"), watch: recipient, now: timestamp)
            XCTAssertEqual(offer?["op"] as? String, "offer")
            XCTAssertEqual(offer?["hash"] as? String, fixtureHash)
            XCTAssertEqual(offer?["n"] as? Int, 1)
            let done = try packet(peer, "astored", job.id)
            XCTAssertNil(job.respond(done, watch: recipient, now: timestamp))
            let request = try packet(peer, "apart", job.id, index: 0)
            for _ in 0..<2 {
                let part = try XCTUnwrap(job.respond(request, watch: recipient, now: timestamp))
                XCTAssertEqual(part["op"] as? String, "part")
                XCTAssertEqual(part["data"] as? String, encoded)
            }
            XCTAssertFalse(job.complete)
            XCTAssertEqual(job.respond(done, watch: recipient, now: timestamp)?["op"] as? String, "stored")
            XCTAssertTrue(job.complete)
            XCTAssertNil(job.respond(request, watch: recipient, now: timestamp))
            var refresh = try RouteOffer(map: map, peer: peer, watch: recipient, now: timestamp)
            let current = try refresh.respond(packet(peer, "area", hash: fixtureHash), watch: recipient, now: timestamp)
            XCTAssertEqual(current?["op"] as? String, "current")
            XCTAssertTrue(refresh.complete)
            XCTAssertEqual(refresh.sent, 0)
        }
    }

    func testOffersStayBoundToWatchTargetTimeAndChunk() throws {
        let map = try fixture(lines: 240)
        XCTAssertThrowsError(try RouteOffer(map: map, peer: .roomtap, watch: recipient))
        var job = try RouteOffer(map: map, peer: .wayrun, watch: recipient, now: timestamp)
        XCTAssertGreaterThan(job.count, 2)
        let offer = try packet(.wayrun, "area")
        XCTAssertNil(job.respond(offer, watch: Data(), now: timestamp))
        XCTAssertNil(try job.respond(packet(.wayloom, "area"), watch: recipient, now: timestamp))
        XCTAssertNil(try job.respond(packet(.wayrun, "area", age: 21), watch: recipient, now: timestamp))
        XCTAssertNil(job.respond(offer, watch: recipient, now: timestamp + 300))
        XCTAssertNotNil(job.respond(offer, watch: recipient, now: timestamp))
        let skip = try packet(.wayrun, "apart", job.id, index: 1)
        XCTAssertNil(job.respond(skip, watch: recipient, now: timestamp))
        let different = try packet(.wayrun, "apart", job.id + 1, index: 0)
        XCTAssertNil(job.respond(different, watch: recipient, now: timestamp))
        var assembled = Data()
        for i in 0..<job.count {
            let request = try packet(.wayrun, "apart", job.id, index: i)
            let part = try XCTUnwrap(job.respond(request, watch: recipient, now: timestamp))
            let chunk = try XCTUnwrap(part["data"] as? String)
            assembled.append(try XCTUnwrap(Data(base64Encoded: chunk)))
        }
        XCTAssertEqual(assembled, try map.encoded())
        let ack = try packet(.wayrun, "astored", job.id)
        XCTAssertNotNil(job.respond(ack, watch: recipient, now: timestamp))
        XCTAssertTrue(job.complete)
    }

    func testNamedAreasNegotiateBothProductsAndUseAll27Chunks() throws {
        let base = try fixture()
        let road = MapLine(kind: .street, points: (0..<6).map { GridPoint(x: 0, y: $0 * 10) })
        let lines = Array(repeating: road, count: 740)
        let names: [String?] = lines.indices.map { "Long Meadow Scenic Drive Extension \($0)" }
        let area = NearbyArea(origin: base.origin, radius: base.radius, lines: lines, labels: names)
        let legacy = try RoutePackage(area)
        let named = try RoutePackage(area, names: true)
        XCTAssertNotEqual(legacy.digest, named.digest)
        XCTAssertLessThanOrEqual(legacy.size, 18_000)
        XCTAssertEqual(named.pieces.count, 27)
        XCTAssertLessThanOrEqual(named.size, 24_300)
        XCTAssertEqual(try RoutePackage(base, names: true).digest, fixtureHash)
        for peer in [Peer.wayloom, .wayrun] {
            var old = try RouteOffer(map: area, peer: peer, watch: recipient, now: timestamp)
            let unchanged = try packet(peer, "area", hash: legacy.digest)
            XCTAssertEqual(old.respond(unchanged, watch: recipient, now: timestamp)?["op"] as? String, "current")
            let start = try packet(peer, "area", index: 2, hash: legacy.digest)
            var job = try RouteOffer(map: area, peer: peer, watch: recipient, names: start.index == 2, now: timestamp)
            let offer = try XCTUnwrap(job.respond(start, watch: recipient, now: timestamp))
            XCTAssertEqual(offer["n"] as? Int, 27)
            XCTAssertEqual(offer["hash"] as? String, named.digest)
            var received = Data()
            for i in 0..<job.count {
                let request = try packet(peer, "apart", job.id, index: i)
                let part = try XCTUnwrap(job.respond(request, watch: recipient, now: timestamp))
                let chunk = try XCTUnwrap(part["data"] as? String)
                received.append(try XCTUnwrap(Data(base64Encoded: chunk)))
            }
            XCTAssertEqual(received, try area.encodedWithNames())
            let ack = try packet(peer, "astored", job.id)
            XCTAssertNotNil(job.respond(ack, watch: recipient, now: timestamp))
            XCTAssertTrue(job.complete)
            XCTAssertNil(Packet(["v": 1, "op": "apart", "id": 18, "t": timestamp,
                                 "sid": job.id, "i": 27], from: peer, now: timestamp))
        }
    }
}
