import Foundation

public struct NearbyArea: Codable, Sendable {
    let origin: Projection
    public let radius: Int
    public let lines: [MapLine]
    /// Parallel to lines. A missing array identifies a pre-label download.
    public let labels: [String?]?
    public var supportsNames: Bool { labels != nil }

    init(origin: Projection, radius: Int, lines: [MapLine], labels: [String?]? = nil) {
        self.origin = origin
        self.radius = radius
        self.lines = lines
        self.labels = labels
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        origin = try fields.decode(Projection.self, forKey: .origin)
        radius = try fields.decode(Int.self, forKey: .radius)
        lines = try fields.decode([MapLine].self, forKey: .lines)
        labels = try fields.decodeIfPresent([String?].self, forKey: .labels)
        if let labels {
            guard labels.count == lines.count else { throw AreaError.invalid }
            for i in labels.indices {
                if let value = labels[i] {
                    guard lines[i].kind != .water, MapNames.clean(value) == value else { throw AreaError.invalid }
                }
            }
        }
    }

    public static func restore(_ bytes: Data) throws -> Self {
        guard bytes.count <= 400_000, let area = try? JSONDecoder().decode(Self.self, from: bytes) else {
            throw AreaError.invalid
        }
        _ = try area.encoded()
        return area
    }

    // WM1. Relative to a coarse center. Two signed 12-bit coordinates at
    // two-meter spacing use three bytes, so the field can keep the packed map.
    public func encoded() throws -> Data {
        guard origin.valid, (150...2800).contains(radius), (1...740).contains(lines.count) else {
            throw AreaError.invalid
        }
        var bytes = Data([87, 77, 1, 0])
        func put<T: FixedWidthInteger>(_ x: T) {
            withUnsafeBytes(of: x.littleEndian) { bytes.append(contentsOf: $0) }
        }
        put(Int32(origin.latE6))
        put(Int32(origin.lonE6))
        put(UInt16(radius))
        put(UInt16(lines.count))
        for line in lines {
            guard (2...80).contains(line.points.count),
                  line.kind != .water || ((4...60).contains(line.points.count) && line.points.first == line.points.last)
            else { throw AreaError.invalid }
            put(UInt8(line.kind.rawValue))
            put(UInt8(line.points.count))
            // A precomputed screen-space culling index avoids a full point
            // scan during Garmin's time-limited initial view callback.
            guard line.points.allSatisfy({ (-4096...4094).contains($0.x) && (-4096...4094).contains($0.y) }) else {
                throw AreaError.invalid
            }
            let xs = line.points.map { ($0.x / 2 + 2048) >> 4 }
            let ys = line.points.map { ($0.y / 2 + 2048) >> 4 }
            put(UInt8(xs.min()!)); put(UInt8(xs.max()!))
            put(UInt8(ys.min()!)); put(UInt8(ys.max()!))
            for point in line.points {
                let x = point.x / 2 + 2048, y = point.y / 2 + 2048
                put(UInt8(x & 255))
                put(UInt8((x >> 8) | ((y & 15) << 4)))
                put(UInt8(y >> 4))
            }
            guard bytes.count <= Trail.maxBytes else { throw AreaError.invalid }
        }
        return bytes
    }
}

struct AreaBuilder {
    private struct Pick {
        let line: MapLine
        let trace: ArraySlice<GridPoint>
        let road: MapNames.Road
        var name: MapNames.Source
        let score: Int
        let cell: Int
        let distance: Int
        var cost: Int { line.points.count * 3 + 6 }
    }
    private let grid: AreaGrid
    private var pool: [Pick] = []
    private var names = MapNames()
    private var total = 0
    private var unique: [[Int]: Int] = [:]
    private var loaded = Set<AreaGrid.Tile>()

    init(grid: AreaGrid) { self.grid = grid }

    mutating func add(_ data: Data, at tile: AreaGrid.Tile) throws {
        guard grid.tiles.contains(tile), loaded.insert(tile).inserted else { throw AreaError.invalid }
        var source = VectorTile()
        let features = try source.decode(data, at: tile, for: grid)
        for label in source.labels { try names.add(label) }
        for shape in features {
            total += shape.points.count
            guard total <= 800_000 else { throw AreaError.invalid }
            if total % 127 == 0 { try Task.checkCancellation() }
            let water = shape.kind == .water
            var line = try Trail.simplify(shape.points, tolerance: water ? 5.5 : 3.0)
            if water {
                for distance in [9.0, 14, 24, 38, 60, 90] where line.count > 60 {
                    line = try Trail.simplify(line, tolerance: distance)
                }
                guard (4...60).contains(line.count), line.first == line.last else { continue }
            }
            var start = 0
            while start + 1 < line.count {
                let end = min(start + (water ? 59 : 40), line.count - 1)
                // Keep geometry two meters apart on the actual watch grid.
                var compact: [GridPoint] = []
                let trace = line[start...end]
                for p in trace {
                    let q = GridPoint(x: p.x / 2 * 2, y: p.y / 2 * 2)
                    if q != compact.last { compact.append(q) }
                }
                start = end
                guard compact.count >= (water ? 4 : 2) else { continue }
                try consider(compact, trace: trace, shape: shape)
            }
        }
    }

    private mutating func consider(_ path: [GridPoint], trace: ArraySlice<GridPoint>,
                                   shape: VectorTile.Shape) throws {
        let kind = shape.kind, weight = shape.weight
        var lowX = 4096, lowY = 4096, highX = -4096, highY = -4096
        var key = [kind.rawValue]
        var length = 0.0
        var previous = path[0]
        for p in path {
            guard abs(p.x) < 4096 && abs(p.y) < 4096 else { return }
            lowX = min(lowX, p.x); highX = max(highX, p.x)
            lowY = min(lowY, p.y); highY = max(highY, p.y)
            length += p.distance(previous)
            key.append((p.x + 4096) * 8192 + p.y + 4096)
            previous = p
        }
        let radius = grid.radius
        guard length >= 8, lowX <= radius, highX >= -radius, lowY <= radius, highY >= -radius else { return }
        if let index = unique[key] {
            // Buffered tiles can contain a second copy of the same line.
            // Keep WM1's first geometry, but never resolve a name by tile order.
            let existing = pool[index].name
            if !pool[index].road.matches(shape.road) ||
                (existing != .absent && shape.name != .absent && shape.name != existing) {
                pool[index].name = .rejected
            } else if existing == .absent {
                pool[index].name = shape.name
            }
            return
        }
        guard pool.count < 100_000 else { throw AreaError.invalid }
        unique[key] = pool.count
        let x = (lowX + highX) / 2, y = (lowY + highY) / 2
        let cell = (x + 4096) / 360 + 32 * ((y + 4096) / 360)
        let dx = max(0, lowX, -highX), dy = max(0, lowY, -highY)
        let distance = Int(hypot(Double(dx), Double(dy)))
        let score = weight * 160 + Int(min(500, length)) + (kind == .water ? 350 : 0) - min(250, path.count * 5)
        pool.append(Pick(line: MapLine(kind: kind, points: path), trace: trace, road: shape.road,
                         name: shape.name, score: score, cell: cell, distance: distance))
    }

    func finish() throws -> NearbyArea {
        try Task.checkCancellation()
        guard !pool.isEmpty else { throw AreaError.empty }
        // Spread the most useful roads across the map. Reserve extra detail
        // near the middle so small trails don't disappear in dense cities.
        var counts = [Int: Int]()
        var ranked: [(Int, Int)] = []
        for (index, item) in pool.enumerated().sorted(by: { $0.element.score > $1.element.score }) {
            let n = counts[item.cell, default: 0]
            counts[item.cell] = n + 1
            let boost = max(0, 1250 - item.distance)
            let rank = item.score + boost - min(n, 100) * (item.distance < 750 ? 28 : 95)
            ranked.append((rank, index))
        }
        var left = Trail.maxBytes - 16
        var result: [Pick] = []
        for (_, index) in ranked.sorted(by: { $0.0 > $1.0 }) {
            if left < 8 || result.count >= 740 { break }
            let pick = pool[index]
            guard pick.cost <= left else { continue }
            left -= pick.cost
            result.append(pick)
        }
        guard result.contains(where: { $0.line.kind != .water }) else { throw AreaError.empty }
        func order(_ kind: MapLine.Kind) -> Int { kind == .water ? 0 : kind.rawValue }
        let sorted = result.sorted { order($0.line.kind) < order($1.line.kind) }
        let labels = try sorted.map { pick -> String? in
            try Task.checkCancellation()
            guard pick.line.kind != .water else { return nil }
            if pick.name != .absent { return pick.name.text }
            return names.match(pick.trace, road: pick.road)
        }
        return NearbyArea(origin: grid.origin, radius: grid.radius, lines: sorted.map(\.line), labels: labels)
    }
}
