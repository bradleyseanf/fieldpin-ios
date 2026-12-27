import Foundation

// OpenFreeMap's named lines and drawing lines are independently clipped,
// simplified and merged. Feature IDs are not a join key between those layers.
struct MapNames {
    // Only a genuinely absent name allows inference. A malformed or
    // contradictory direct tag must not be replaced by a neighbour's name.
    enum Source: Equatable {
        case absent, rejected, named(String)

        init(_ value: String?, conflicting: Bool) {
            guard let value else { self = .absent; return }
            guard !conflicting, let name = MapNames.clean(value) else { self = .rejected; return }
            self = .named(name)
        }

        var text: String? {
            if case .named(let name) = self { return name }
            return nil
        }
    }

    struct Road {
        let category: String
        let subtype: String

        func matches(_ other: Self) -> Bool {
            category == other.category &&
                (subtype.isEmpty || other.subtype.isEmpty || subtype == other.subtype)
        }
    }

    // Keep the local OSM spelling. Never cut a UTF-8 sequence or turn an
    // overlong name into what might look like a different road.
    static func clean(_ value: String) -> String? {
        guard !value.isEmpty, value.utf8.count <= 512 else { return nil }
        let name = value.trimmingCharacters(in: .whitespaces).precomposedStringWithCanonicalMapping
        guard (1...48).contains(name.utf8.count),
              name.rangeOfCharacter(from: .alphanumerics) != nil else { return nil }
        for scalar in name.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: return nil
            case .format where scalar.value != 0x200C && scalar.value != 0x200D: return nil
            default: if scalar.value == 0xFFFD { return nil }
            }
        }
        return name
    }

    private struct Cell: Hashable {
        let x: Int
        let y: Int
    }

    private struct Segment {
        let road: Road
        let name: String?
        let x: Double
        let y: Double
        let dx: Double
        let dy: Double
        let length2: Double
    }

    private var segments: [Segment] = []
    private var cells: [Cell: [Int]] = [:]
    private var references = 0
    private var overloaded = false

    mutating func add(_ shape: VectorTile.Shape) throws {
        guard !overloaded, shape.name != .absent, shape.kind != .water else { return }
        // Index 64 m cells in the encodable map bounds. Extend each box by
        // the matching tolerance so queries at cell boundaries need one lookup.
        for (a, b) in zip(shape.points, shape.points.dropFirst()) where a != b {
            let left = max(-64, (min(a.x, b.x) - 3) >> 6)
            let right = min(63, (max(a.x, b.x) + 3) >> 6)
            let top = max(-64, (min(a.y, b.y) - 3) >> 6)
            let bottom = min(63, (max(a.y, b.y) + 3) >> 6)
            guard left <= right, top <= bottom else { continue }
            references += (right - left + 1) * (bottom - top + 1)
            guard references <= 180_000, segments.count < 65_536 else {
                // A partial index could hide a conflicting street. Keep all
                // drawing geometry and direct names, discard inferred labels.
                overloaded = true
                segments.removeAll()
                cells.removeAll()
                return
            }
            let id = segments.count
            if id % 256 == 0 { try Task.checkCancellation() }
            let dx = Double(b.x - a.x), dy = Double(b.y - a.y)
            segments.append(Segment(road: shape.road, name: shape.name.text, x: Double(a.x), y: Double(a.y),
                                    dx: dx, dy: dy, length2: dx * dx + dy * dy))
            for y in top...bottom {
                for x in left...right { cells[Cell(x: x, y: y), default: []].append(id) }
            }
        }
    }

    // Sample along the length of each selected line before rounding to the
    // watch grid. Opposite directions are equivalent. An intersection, adjacent
    // sidewalk, short overlap or competing name must not label an entire street.
    func match(_ points: ArraySlice<GridPoint>, road: Road) -> String? {
        guard !segments.isEmpty, points.count >= 2 else { return nil }
        let lengths = zip(points, points.dropFirst()).map { $0.distance($1) }
        let length = lengths.reduce(0, +)
        guard length >= 6 else { return nil }
        let count = max(5, min(64, Int(ceil(length / 8))))
        var edge = 0, covered = 0, close = 0
        var start = 0.0
        var answer: String?
        for i in 0..<count {
            let at = (Double(i) + 0.5) * length / Double(count)
            while edge + 1 < lengths.count && at >= start + lengths[edge] {
                start += lengths[edge]
                edge += 1
            }
            let a = points[points.startIndex + edge], b = points[points.startIndex + edge + 1]
            let dx = Double(b.x - a.x), dy = Double(b.y - a.y)
            guard lengths[edge] > 0 else { continue }
            let t = (at - start) / lengths[edge]
            let x = Double(a.x) + t * dx, y = Double(a.y) + t * dy
            let cell = Cell(x: Int(floor(x / 64)), y: Int(floor(y / 64)))
            guard let candidates = cells[cell] else { continue }
            guard candidates.count <= 512 else { return nil }
            var nearest = Double.infinity
            for id in candidates {
                let s = segments[id]
                guard s.road.matches(road) else { continue }
                let dot = s.dx * dx + s.dy * dy
                // Parallel to within about 18 degrees, in either direction.
                guard dot * dot >= 0.9 * (dx * dx + dy * dy) * s.length2 else { continue }
                let px = x - s.x, py = y - s.y
                let along = min(1, max(0, (px * s.dx + py * s.dy) / s.length2))
                let ex = px - along * s.dx, ey = py - along * s.dy
                let distance2 = ex * ex + ey * ey
                guard distance2 <= 9 else { continue }
                guard let name = s.name else { return nil }
                if let answer, answer != name { return nil }
                answer = name
                nearest = min(nearest, distance2)
            }
            if nearest <= 9 { covered += 1 }
            if nearest <= 1.25 * 1.25 { close += 1 }
        }
        guard covered * 5 >= count * 4, close * 2 >= count else { return nil }
        return answer
    }
}

extension NearbyArea {
    /// WM2 keeps every WM1 geometry byte and appends a bounded name dictionary.
    /// A nameless map stays WM1, including a newly downloaded rural area.
    public func encodedWithNames() throws -> Data {
        var bytes = try encoded()
        guard let labels else { return bytes }
        guard labels.count == lines.count else { throw AreaError.invalid }
        var room = 24_300 - bytes.count - 1 - lines.count
        var table = Data()
        var ids: [String: UInt8] = [:]
        var indices = [UInt8](repeating: 0, count: lines.count)
        // Preserve the existing ranking within each class. Reserve scarce
        // dictionary entries for major roads before smaller streets and paths.
        for kind in [MapLine.Kind.major, .street, .path] {
            for i in lines.indices where lines[i].kind == kind {
                guard let value = labels[i], let name = MapNames.clean(value) else { continue }
                if let id = ids[name] { indices[i] = id; continue }
                let size = name.utf8.count
                guard ids.count < 255, size + 1 <= room else { continue }
                let id = UInt8(ids.count + 1)
                ids[name] = id
                indices[i] = id
                table.append(UInt8(size))
                table.append(contentsOf: name.utf8)
                room -= size + 1
            }
        }
        guard !ids.isEmpty else { return bytes }
        bytes[2] = 2
        bytes.append(UInt8(ids.count))
        bytes.append(contentsOf: indices)
        bytes.append(table)
        return bytes
    }
}
