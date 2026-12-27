import XCTest
@testable import FieldpinKit

final class MapNameTests: XCTestCase {
    // An offline MVT writer. Build different label and drawing features so a
    // test cannot accidentally pass by joining on IDs or feature positions.
    private struct Road {
        var name: String?
        var roadClass = "minor"
        var points = [(2000, 2048), (2500, 2048)]
        var tags: [(String, String)] = []
    }

    private func layer(_ name: String, _ features: [Road]) -> Data {
        func word(_ n: Int) -> [UInt8] {
            n < 128 ? [UInt8(n)] : [UInt8(n & 127) | 128] + word(n >> 7)
        }
        func field(_ tag: UInt8, _ bytes: [UInt8]) -> [UInt8] {
            [tag] + word(bytes.count) + bytes
        }
        func delta(_ n: Int) -> [UInt8] { word(n < 0 ? -2 * n - 1 : 2 * n) }
        var layer = field(10, Array(name.utf8))
        var keys: [String] = [], values: [String] = []
        for road in features {
            var tags = [("class", road.roadClass)] + road.tags
            if let name = road.name { tags.append(("name", name)) }
            var pairs: [UInt8] = []
            for (key, value) in tags {
                if !keys.contains(key) { keys.append(key) }
                if !values.contains(value) { values.append(value) }
                pairs += word(keys.firstIndex(of: key)!) + word(values.firstIndex(of: value)!)
            }
            var x = 0, y = 0
            var path: [UInt8] = [9]
            for (i, point) in road.points.enumerated() {
                if i == 1 { path += word((road.points.count - 1) << 3 | 2) }
                path += delta(point.0 - x) + delta(point.1 - y)
                (x, y) = point
            }
            layer += field(18, field(18, pairs) + [24, 2] + field(34, path))
        }
        for key in keys { layer += field(26, Array(key.utf8)) }
        for value in values { layer += field(34, field(10, Array(value.utf8))) }
        return Data(field(26, layer + [40, 128, 32, 120, 2]))
    }

    private func build(_ roads: [Road], _ labels: [Road] = []) throws -> NearbyArea {
        let grid = try AreaGrid(latitude: 40.785496, longitude: -73.962078)
        var builder = AreaBuilder(grid: grid)
        let data = layer("transportation_name", labels) + layer("transportation", roads)
        try builder.add(data, at: grid.tiles[4])
        return try builder.finish()
    }

    func testReversedFragmentsUseLocalSpellingAndPreserveWM1() throws {
        let drawing = [Road()]
        let labels = [
            Road(name: "Café 大道", points: [(2500, 2048), (2250, 2048)], tags: [("name_en", "English")]),
            Road(name: "Cafe\u{301} 大道", points: [(2000, 2048), (2250, 2048)])
        ]
        let named = try build(drawing, labels)
        XCTAssertEqual(named.labels, ["Café 大道"])
        XCTAssertEqual(try named.encoded(), try build(drawing).encoded())
        XCTAssertThrowsError(try build([], labels))
        let direct = try build([Road(name: "  うみ通り  ")], labels)
        XCTAssertEqual(direct.labels, ["うみ通り"])
        XCTAssertEqual(try NearbyArea.restore(JSONEncoder().encode(direct)).labels, direct.labels)
    }

    func testNoNamesAtCrossingsOnParallelStreetsOrWithIncompleteEvidence() throws {
        let candidates: [[Road]] = [
            [Road(name: "Cross", points: [(2250, 1800), (2250, 2350)])],
            [Road(name: "Parallel", points: [(2000, 2054), (2500, 2054)])],
            [Road(name: "Short", points: [(2000, 2048), (2160, 2048)])],
            [Road(name: "Different class", roadClass: "service")],
            [Road(name: "Private", tags: [("access", "private")])],
            [Road(name: "Tunnel", tags: [("brunnel", "tunnel")])],
            [Road(tags: [("name:en", "English"), ("ref", "N1")])],
            [Road(name: "East"), Road(name: "West")],
            [Road(name: "A", points: [(2000, 2048), (2250, 2048)]),
             Road(name: "B", points: [(2250, 2048), (2500, 2048)])]
        ]
        for labels in candidates {
            let area = try build([Road()], labels)
            XCTAssertEqual(area.labels, [nil], "\(labels)")
            XCTAssertEqual(try area.encodedWithNames(), try area.encoded())
        }
        let sidewalk = Road(roadClass: "path", tags: [("subclass", "sidewalk")])
        let crossing = Road(name: "Crossing", roadClass: "path", tags: [("subclass", "crossing")])
        XCTAssertEqual(try build([sidewalk], [crossing]).labels, [nil])
    }

    func testNamesAreWholeValidUTF8OrAbsent() throws {
        let limit = String(repeating: "道", count: 16)
        XCTAssertEqual(try build([Road(name: limit)]).labels, [limit])
        for unsafe in [limit + "道", "\nLine", "A\u{202e}B", "A\u{fffd}", "A\u{0}B", "  ", "---"] {
            XCTAssertEqual(try build([Road(name: unsafe)]).labels, [nil])
        }
        XCTAssertEqual(try build([Road(name: "B", tags: [("name", "A")])]).labels, [nil])
    }

    func testConflictsStayHiddenAcrossDuplicateDrawingsAndLabelLayers() throws {
        let a = Road(name: "A"), b = Road(name: "B")
        let invalid = Road(name: String(repeating: "道", count: 17))
        for drawings in [[a, b], [b, a], [a, b, a], [invalid]] {
            let result = try build(drawings, [a])
            XCTAssertEqual(result.labels, [nil])
            XCTAssertEqual(try result.encoded(), try build([Road()]).encoded())
        }
        XCTAssertEqual(try build([Road()], [a, invalid]).labels, [nil])
        XCTAssertEqual(try build([Road(), a]).labels, ["A"])
        XCTAssertEqual(try build([a, Road()]).labels, ["A"])
    }

    func testNameCanContinueAcrossATileSeamInEitherArrivalOrder() throws {
        let grid = try AreaGrid(latitude: 40.785496, longitude: -73.962078)
        let drawing = Road(points: [(3996, 2048), (4196, 2048)])
        let left = Road(name: "Seam", points: [(3996, 2048), (4096, 2048)])
        let right = Road(name: "Seam", points: [(0, 2048), (100, 2048)])
        let west = layer("transportation", [drawing]) + layer("transportation_name", [left])
        let east = layer("transportation_name", [right])
        let tiles = [(west, grid.tiles[4]), (east, grid.tiles[7])]
        for inputs in [tiles, Array(tiles.reversed())] {
            var builder = AreaBuilder(grid: grid)
            for (data, tile) in inputs { try builder.add(data, at: tile) }
            XCTAssertEqual(try builder.finish().labels, ["Seam"])
        }
    }

    func testLegacyAndNewNamelessDownloadsAreDistinguishable() throws {
        let area = try build([Road()])
        let legacy = NearbyArea(origin: area.origin, radius: area.radius, lines: area.lines)
        let old = try NearbyArea.restore(JSONEncoder().encode(legacy))
        let new = try NearbyArea.restore(JSONEncoder().encode(area))
        XCTAssertFalse(old.supportsNames)
        XCTAssertTrue(new.supportsNames)
        XCTAssertEqual(try old.encodedWithNames(), try new.encodedWithNames())
        XCTAssertEqual(try new.encodedWithNames(), try old.encoded())
        for labels: [String?] in [[], ["A", "B"], ["A\nB"]] {
            let invalid = NearbyArea(origin: area.origin, radius: area.radius, lines: area.lines, labels: labels)
            XCTAssertThrowsError(try NearbyArea.restore(JSONEncoder().encode(invalid)))
        }
    }

    func testWM2ContainsOnlyOneEntryPerNameAndNoWaterLabels() throws {
        let area = try build([Road()])
        let lake = MapLine(kind: .water, points: [GridPoint(x: 0, y: 0), GridPoint(x: 0, y: 10),
                                                 GridPoint(x: 10, y: 0), GridPoint(x: 0, y: 0)])
        let street = area.lines[0]
        let major = MapLine(kind: .major, points: street.points)
        let sample = NearbyArea(origin: area.origin, radius: area.radius,
                                lines: [lake, street, major, street, street], labels: [nil, "山", "Oak", nil, "山"])
        var expected = try sample.encoded()
        expected[2] = 2
        expected.append(contentsOf: [2, 0, 2, 1, 0, 2])
        expected.append(contentsOf: [3] + Array("Oak".utf8) + [3] + Array("山".utf8))
        XCTAssertEqual(try sample.encodedWithNames(), expected)
        let bad = NearbyArea(origin: area.origin, radius: area.radius, lines: [lake, street], labels: ["Lake", nil])
        XCTAssertThrowsError(try NearbyArea.restore(JSONEncoder().encode(bad)))
        XCTAssertEqual(try bad.encodedWithNames(), try bad.encoded())
    }

    func testDictionaryCountBudgetAndPriority() throws {
        let area = try build([Road()])
        let street = area.lines[0]
        var lines = Array(repeating: street, count: 300)
        lines[299] = MapLine(kind: .major, points: street.points)
        var names = (0..<300).map { "Street \($0)" }
        names[298] = names[0]
        let map = NearbyArea(origin: area.origin, radius: area.radius, lines: lines, labels: names)
        let start = try map.encoded().count
        let wire = try map.encodedWithNames()
        XCTAssertEqual(wire[start], 255)
        let ids = Array(wire[(start + 1)...(start + 300)])
        XCTAssertEqual(ids[299], 1)
        XCTAssertEqual(ids[298], ids[0])
        XCTAssertEqual(ids[253], 255)
        XCTAssertEqual(ids[254], 0)
    }

    func testDictionaryByteBudgetRetainsEveryGeometry() throws {
        let area = try build([Road()])
        let street = MapLine(kind: .street, points: (0..<6).map { GridPoint(x: $0 * 2, y: 0) })
        let names = (0..<740).map { String($0) + String(repeating: "x", count: 48 - String($0).count) }
        let map = NearbyArea(origin: area.origin, radius: area.radius,
                             lines: Array(repeating: street, count: 740), labels: names)
        var geometry = try map.encoded()
        geometry[2] = 2
        let wire = try map.encodedWithNames()
        XCTAssertEqual(wire.prefix(geometry.count), geometry)
        XCTAssertEqual(wire.count, 24_299)
        XCTAssertEqual(wire[geometry.count], 118)
        XCTAssertEqual(wire[geometry.count + 118], 118)
        XCTAssertEqual(wire[geometry.count + 119], 0)
    }
}
