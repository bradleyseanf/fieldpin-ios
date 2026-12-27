import XCTest
@testable import FieldpinKit

final class AreaTests: XCTestCase {
    let latitude = 40.785496, longitude = -73.962078

    func testGridUsesNineTilesAndCoarseCenter() throws {
        let grid = try AreaGrid(latitude: latitude, longitude: longitude)
        XCTAssertEqual(Set(grid.tiles).count, 9)
        XCTAssertEqual(grid.tiles[4], .init(x: 4825, y: 6155))
        XCTAssertGreaterThanOrEqual(grid.radius, 1800)
        XCTAssertNotEqual(grid.origin.latE6, Int(latitude * 1e6))
        XCTAssertNotEqual(grid.origin.lonE6, Int(longitude * 1e6))
        for lon in [-180.0, -179.998, 179.998, 180.0] {
            let edge = try AreaGrid(latitude: 0, longitude: lon)
            XCTAssertTrue(edge.tiles.allSatisfy { (0...16383).contains($0.worldX) })
        }
        for lat in [-86.0, 90, .nan, .infinity] {
            XCTAssertThrowsError(try AreaGrid(latitude: lat, longitude: 0))
        }
    }

    func testTileJSONNeverControlsHost() throws {
        func token(_ template: String) throws -> String {
            try NearbyMaps.version(JSONEncoder().encode(["tiles": [template]]))
        }
        let base = "https://tiles.openfreemap.org/planet/"
        let suffix = "/{z}/{x}/{y}.pbf"
        XCTAssertEqual(try token(base + "20251204_120000_pt" + suffix), "20251204_120000_pt")
        for bad in ["https://example.org/test", "http://tiles.openfreemap.org/planet/t",
                    base + "..", base + "../new", base + "a?query", base + "b%2Fb", base + "x#y"] {
            XCTAssertThrowsError(try token(bad + suffix))
        }
    }

    func testSyntheticTile() throws {
        // One synthetic, eastbound minor road from (2048,2048) to (2112,2048).
        // Unrelated fields and non-transport layers need no dependencies.
        let geometry: [UInt8] = [9, 128, 32, 128, 32, 10, 128, 1, 0]
        let feature: [UInt8] = [18, 2, 0, 0, 24, 2, 34, UInt8(geometry.count)] + geometry
        var layer = [UInt8]([10, 14]) + Array("transportation".utf8)
        layer += [18, UInt8(feature.count)] + feature + [26, 5] + Array("class".utf8)
        layer += [34, 7, 10, 5] + Array("minor".utf8) + [40, 128, 32, 120, 2]
        let bytes = Data([26, UInt8(layer.count)] + layer)
        let grid = try AreaGrid(latitude: latitude, longitude: longitude)
        var builder = AreaBuilder(grid: grid)
        try builder.add(bytes, at: grid.tiles[4])
        let area = try builder.finish()
        XCTAssertEqual(area.lines.first?.kind, .street)
        let encoded = try area.encoded()
        XCTAssertEqual(encoded.count, 28)
        XCTAssertEqual(Array(encoded.prefix(4)), [87, 77, 1, 0])
        XCTAssertEqual(encoded[16], 2)
        XCTAssertEqual(encoded[17], 2)
        let restored = try NearbyArea.restore(JSONEncoder().encode(area))
        XCTAssertEqual(try restored.encoded(), encoded)
        XCTAssertThrowsError(try builder.add(bytes, at: grid.tiles[4]))
        for cut in 1..<bytes.count {
            var invalid = AreaBuilder(grid: grid)
            XCTAssertThrowsError(try invalid.add(Data(bytes.prefix(cut)), at: grid.tiles[4]))
        }
    }

    func testRejectsMalformedInputAndEmptyMaps() throws {
        let grid = try AreaGrid(latitude: latitude, longitude: longitude)
        for bytes in [Data([0]), Data([26, 1, 128]), Data([255, 255, 255, 255, 255]),
                      Data([26, 7]), Data(repeating: 0, count: 3_900_001)] {
            var reader = VectorTile()
            XCTAssertThrowsError(try reader.decode(bytes, at: grid.tiles[4], for: grid))
        }
        XCTAssertThrowsError(try AreaBuilder(grid: grid).finish())
        XCTAssertThrowsError(try NearbyArea.restore(Data()))
        XCTAssertThrowsError(try NearbyArea(origin: grid.origin, radius: 100, lines: []).encoded())
    }
}
