import XCTest
import CryptoKit
@testable import FieldpinKit

final class TrailTests: XCTestCase {
    private func gpx(_ content: String) -> Data {
        Data("<gpx version=\"1.1\">\(content)</gpx>".utf8)
    }

    private let example = """
    <trk><trkseg>
    <trkpt lat="40" lon="-73.001"/>
    <trkpt lat="40" lon="-73"/>
    <trkpt lat="39.999" lon="-73"/>
    <trkpt lat="39.999" lon="-72.999"/>
    </trkseg></trk>
    """

    func testTurnsAndCoordinateSigns() throws {
        let trail = try Trail.readGPX(gpx(example), named: "  Café Walk ")
        XCTAssertEqual(trail.name, "Cafe Walk")
        XCTAssertEqual(trail.points.count, 4)
        XCTAssertEqual(trail.cues.map(\.turn), [.right,.left])
        XCTAssertEqual(trail.length, 281, accuracy: 3)
        XCTAssertLessThan(trail.points[0].x, trail.points[1].x)
        XCTAssertLessThan(trail.points[1].y, trail.points[2].y)
    }

    func testGPXRouteInsteadOfTrackAndNamespace() throws {
        let xml = """
        <gpx xmlns="http://www.topografix.com/GPX/1/1">
        <rte><rtept lat="0" lon="0"/><rtept lat="0" lon="0.001"/></rte>
        </gpx>
        """
        let trail = try Trail.readGPX(Data(xml.utf8), named: "Test")
        XCTAssertEqual(trail.length, 112, accuracy: 1)
        XCTAssertTrue(trail.cues.isEmpty)
    }

    func testRejectsMalformedAndUnsupportedDocuments() throws {
        for bad in [
            "<!DOCTYPE gpx><gpx/>",
            "<gpx><trk><trkseg><trkpt lat=\"nan\" lon=\"1\"/></trkseg></trk></gpx>",
            "<gpx>\(example)\(example)</gpx>",
            "<gpx>\(example.replacingOccurrences(of: "40", with: "90"))</gpx>",
            "<unrelated>\(example)</unrelated>",
            "<gpx><trk><trkseg><trkpt lat=\"1\" lon=\"1\"/></trkseg><trkseg><trkpt lat=\"2\" lon=\"2\"/></trkseg></trk></gpx>",
            "<gpx>\(String(repeating: "<tag>", count: 80))</gpx>"
        ] { XCTAssertThrowsError(try Trail.readGPX(Data(bad.utf8), named: "Test")) }
    }

    func testRouteRoundTripAndWire() throws {
        let trail = try Trail.readGPX(gpx(example), named: "South")
        let archive = try JSONEncoder().encode(trail)
        let loaded = try Trail.fromArchive(archive)
        let bytes = try loaded.encoded()
        XCTAssertEqual(bytes.prefix(4), Data([87,76,1,0]))
        XCTAssertEqual(bytes[12], 4)
        XCTAssertEqual(bytes[14], 2)
        XCTAssertEqual(bytes[18], 5)
        let package = try RoutePackage(trail)
        let joined = try package.pieces.map { try XCTUnwrap(Data(base64Encoded: $0)) }.reduce(Data(), +)
        XCTAssertEqual(joined, bytes)
        XCTAssertEqual(package.digest, Data(SHA256.hash(data: bytes)).base64EncodedString())
    }

    func testLocalMapInputLimits() throws {
        let trail = try Trail.readGPX(gpx(example), named: "Private")
        XCTAssertThrowsError(try trail.addingMap(Data(repeating: 0, count: 10_000_001)))
        XCTAssertThrowsError(try trail.addingMap(Data("invalid".utf8)))
        XCTAssertFalse(trail.hasDetail)
    }

    func testContextIncludesLocalPathsOnly() throws {
        let trail = try Trail.readGPX(gpx(example), named: "Private")
        let nearby = #"{"tags":{"highway":"path"},"geometry":[{"lat":40,"lon":-73},{"lat":40,"lon":-73.001}]}"#
        let distant = nearby.replacingOccurrences(of: "40", with: "50")
        let data = Data("{\"elements\":[\(nearby),\(distant)]}".utf8)
        let mapped = try trail.addingMap(data)
        XCTAssertEqual(mapped.lines.count, 1)
        XCTAssertEqual(try mapped.encoded()[3], 1)
        XCTAssertThrowsError(try trail.addingMap(Data(#"{"elements":[]}"#.utf8)))
    }

    func testLongLoopAndInvalidBounds() throws {
        let circle = (0...8000).map { i -> Geo in
            let angle = Double(i) * .pi / 4000
            return Geo(lat: 40 + 0.01 * sin(angle), lon: -73 + 0.01 * cos(angle))
        }
        let trail = try Trail(track: circle, name: "Loop")
        XCTAssertLessThan(trail.points.count, 200)
        XCTAssertEqual(trail.points.first, trail.points.last)
        XCTAssertTrue(trail.cues.isEmpty)
        XCTAssertThrowsError(try Trail(track: [Geo(lat: 1, lon: 1),Geo(lat: 2, lon: 1)],name: "Far"))
        XCTAssertThrowsError(try Trail(track: [Geo(lat: 1, lon: 1),Geo(lat: 1, lon: 1)],name: "Point"))
    }
    func testLocalOSMAndMissingNodes() throws {
        let trail = try Trail.readGPX(gpx(example), named: "Test")
        let sample = """
        <osm version="0.6">
        <node id="1" lat="40" lon="-73"/>
        <node id="2" lat="40" lon="-73.001"/>
        <way id="42"><nd ref="1"/><nd ref="2"/><tag k="highway" v="footway"/></way>
        <way id="44"><nd ref="1"/><nd ref="9"/><tag k="highway" v="path"/></way>
        </osm>
        """
        let mapped = try trail.addingMap(Data(sample.utf8))
        XCTAssertEqual(mapped.lines.count, 1)
        XCTAssertEqual(mapped.lines.first?.kind, .path)
        XCTAssertThrowsError(try trail.addingMap(Data(("<!DOCTYPE osm>" + sample).utf8)))
        XCTAssertThrowsError(try trail.addingMap(Data("<osm>".utf8)))
    }
}
