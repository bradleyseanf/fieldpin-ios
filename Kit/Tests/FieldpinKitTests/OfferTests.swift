import Foundation
import XCTest
@testable import FieldpinKit

final class OfferTests: XCTestCase {
    private let chosen = Data([8, 2])
    private func request(_ op: String, _ id: Int = 0, _ index: Int = 0, at t: Int = 1000) throws -> Packet {
        try XCTUnwrap(Packet(["v": 1, "op": op, "sid": id, "t": t, "i": index, "id": 20 + index], from: .wayloom, now: t))
    }

    func testFullTransferMatchesBothWatchSizes() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let sample = root.appendingPathComponent("Fieldpin/Resources/Reservoir.json")
        let trail = try Trail.fromArchive(Data(contentsOf: sample))
        var job = try RouteOffer(trail, watch: chosen, now: 1000)
        let offer = try XCTUnwrap(job.respond(request("sync"), watch: chosen, now: 1000))
        XCTAssertEqual(offer["hash"] as? String, "dLZ3j6qhOJtDZrEVt7uc6AcR5k7JIDaYDC0wp5RybbU=")
        XCTAssertEqual(offer["n"] as? Int, 6)
        XCTAssertNil(try job.respond(request("done",job.id), watch: chosen, now: 1000))
        XCTAssertNil(try job.respond(request("part",job.id,2), watch: chosen, now: 1000))
        var output = Data()
        for i in 0..<job.count {
            let chunk = try XCTUnwrap(job.respond(request("part",job.id,i), watch: chosen, now: 1000))
            let raw = try XCTUnwrap(chunk["data"] as? String)
            output.append(try XCTUnwrap(Data(base64Encoded: raw)))
        }
        XCTAssertEqual(output, try trail.encoded())
        let done = try job.respond(request("done",job.id), watch: chosen, now: 1000)
        XCTAssertEqual(done?["op"] as? String,"stored")
        XCTAssertTrue(job.complete)
        XCTAssertNil(try job.respond(request("sync"), watch: chosen, now: 1000))
    }

    func testOnlyTheOfferedWatchAndSessionCanRead() throws {
        let trail = try Trail(track: [.init(lat: 40,lon: -73),.init(lat: 40.002,lon: -73)], name: "Lane")
        var job = try RouteOffer(trail, watch: chosen, now: 1000)
        XCTAssertNil(try job.respond(request("sync"), watch: Data([3]), now: 1000))
        XCTAssertNil(try job.respond(request("part",job.id), watch: chosen, now: 1000))
        XCTAssertNotNil(try job.respond(request("sync"), watch: chosen, now: 1000))
        XCTAssertNil(try job.respond(request("part",job.id+1), watch: chosen, now: 1000))
        XCTAssertNil(try job.respond(request("part",job.id), watch: chosen, now: 1040))
        XCTAssertNil(try job.respond(request("part",job.id, at: 1300), watch: chosen, now: 1300))
    }
}
