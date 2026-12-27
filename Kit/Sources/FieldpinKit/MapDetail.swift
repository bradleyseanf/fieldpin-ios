import Foundation

// Only parses a user-selected, local OSM export. No networking.
enum MapDetail {
    struct Response: Decodable {
        struct Way: Decodable {
            let tags: [String: String]?
            let geometry: [Geo?]?
        }
        let elements: [Way]
    }
    private struct Candidate {
        let line: MapLine
        let rank: Double
    }
    private static func kind(_ tags: [String: String]?) -> MapLine.Kind? {
        guard let tags else { return nil }
        if tags["natural"] == "water" { return .water }
        switch tags["highway"] {
        case "primary","secondary","tertiary": return .major
        case "residential","living_street","unclassified","service": return .street
        case "path","steps","footway","cycleway","bridleway","pedestrian","track": return .path
        default: return nil
        }
    }

    /// Score path fragments by distance to an indexed sample of the route.
    /// Each watch redraw has a fixed budget for lines and points.
    static func read(_ bytes: Data, course: Trail) throws -> [MapLine] {
        guard bytes.count <= 10_000_000 else { throw TrailError.mapTooBig }
        let ways: [Response.Way]
        if bytes.first(where: { ![9,10,13,32,239,187,191].contains($0) }) == 60 {
            ways = try OSMReader.read(bytes)
        } else {
            guard let parsed = try? JSONDecoder().decode(Response.self, from: bytes),
                  parsed.elements.count <= 28_000 else { throw TrailError.mapTooBig }
            ways = parsed.elements
        }
        let cell = 80
        func key(_ x: Int, _ y: Int) -> Int { (x + 512) * 1536 + y + 512 }
        var occupied = Set<Int>()
        for (a,b) in zip(course.points,course.points.dropFirst()) {
            let steps = Int(a.distance(b) / 45) + 1
            for i in 0...steps {
                occupied.insert(key((a.x + (b.x - a.x) * i / steps) / cell,
                                    (a.y + (b.y - a.y) * i / steps) / cell))
            }
        }
        var distances: [Int: Double] = [:]
        func distance(_ point: GridPoint) -> Double {
            let x = point.x / cell, y = point.y / cell
            let k = key(x,y)
            if let value = distances[k] { return value }
            var nearest = 100
            for i in -7...7 {
                for j in -7...7 where i*i + j*j < nearest && occupied.contains(key(x+i, y+j)) {
                    nearest = i*i + j*j
                }
            }
            let d = sqrt(Double(nearest)) * Double(cell)
            distances[k] = d
            return d
        }

        var candidates: [Candidate] = []
        var count = 0
        for way in ways {
            try Task.checkCancellation()
            guard let type = kind(way.tags), let geometry = way.geometry,
                  (2...5000).contains(geometry.count) else { continue }
            count += geometry.count
            if count > 130_000 { throw TrailError.mapTooBig }
            var raw: [GridPoint] = []
            for entry in geometry {
                guard let geo = entry, geo.valid else { raw = []; break }
                let projected = course.origin.point(geo)
                guard projected.valid else { raw = []; break }
                if raw.last != projected { raw.append(projected) }
            }
            guard raw.count >= 2 else { continue }
            var path = try Trail.simplify(raw, tolerance: 3.5)
            if type == .water {
                guard path.first == path.last else { continue }
                for t in [6.0, 12, 24, 36] where path.count > 60 {
                    path = try Trail.simplify(raw, tolerance: t)
                }
                guard (4...60).contains(path.count) else { continue }
            }
            var start = 0
            while start + 1 < path.count {
                let stop = min(start + 80, path.count - 1)
                let slice = Array(path[start...stop])
                start = stop
                var score = slice.map(distance).min() ?? 800
                var length = 0.0
                for (p,q) in zip(slice,slice.dropFirst()) {
                    length += p.distance(q)
                    let mid = GridPoint(x: (p.x+q.x)/2, y: (p.y+q.y)/2)
                    score = min(score, distance(mid))
                }
                guard score < 650, length > 3 else { continue }
                switch type {
                case .water: score -= 400
                case .major: score -= 135
                case .street: score -= 45
                case .path: break
                }
                score -= min(length, 480) * 0.20
                candidates.append(Candidate(line: MapLine(kind: type, points: slice), rank: score))
            }
        }
        var chosen: [MapLine] = []
        var budget = 2100
        for candidate in candidates.sorted(by: { $0.rank < $1.rank }) {
            if chosen.count >= 300 || budget < 2 { break }
            if candidate.line.points.count <= budget {
                chosen.append(candidate.line)
                budget -= candidate.line.points.count
            }
        }
        return chosen.sorted { ($0.kind == .water ? 0 : $0.kind.rawValue) < ($1.kind == .water ? 0 : $1.kind.rawValue) }
    }
}
