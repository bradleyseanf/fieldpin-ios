import Foundation
import CryptoKit

public enum TrailError: LocalizedError {
    case oversized, invalidXML, invalidPoint, disconnected, tooShort, tooWide, tooDetailed, noMap, mapTooBig, damaged

    public var errorDescription: String? {
        switch self {
        case .oversized: "Choose a GPX under 5 MB with up to 30,000 points."
        case .invalidXML: "Choose a UTF-8 GPX track or route."
        case .invalidPoint: "The route contains an invalid location."
        case .disconnected: "Choose one continuous track or route."
        case .tooShort: "Choose a route at least 20 meters long."
        case .tooWide: "Split this course into smaller sections."
        case .tooDetailed: "This route has too many turns. Split it into sections."
        case .noMap: "No usable paths here. You can still send the route."
        case .mapTooBig: "Choose a smaller OpenStreetMap file with way geometry, up to 10 MB."
        case .damaged: "The saved course can’t be opened."
        }
    }
}

struct Geo: Decodable, Sendable {
    let lat: Double
    let lon: Double
    var valid: Bool {
        lat.isFinite && lon.isFinite && abs(lat) <= 85 && abs(lon) <= 180
    }
}

public struct GridPoint: Codable, Equatable, Sendable {
    public let x: Int
    public let y: Int
    func distance(_ other: GridPoint) -> Double {
        hypot(Double(x - other.x), Double(y - other.y))
    }
    var valid: Bool { (-32000...32000).contains(x) && (-32000...32000).contains(y) }
    func squaredDistance(to start: GridPoint, _ end: GridPoint) -> Double {
        let dx = Double(end.x - start.x), dy = Double(end.y - start.y)
        let px = Double(x - start.x), py = Double(y - start.y)
        let d = dx * dx + dy * dy
        let t = d == 0 ? 0 : min(1, max(0, (px * dx + py * dy) / d))
        let a = px - t * dx, b = py - t * dy
        return a * a + b * b
    }
}

struct Projection: Codable, Sendable {
    let latE6: Int
    let lonE6: Int
    static let meters = 111_195.0
    var longitudeScale: Double { Self.meters * cos(Double(latE6) * .pi / 180_000_000) }
    var valid: Bool { (-85_000_000...85_000_000).contains(latE6) && (-180_000_000...180_000_000).contains(lonE6) }

    func point(_ location: Geo) -> GridPoint {
        GridPoint(x: Int(((location.lon - Double(lonE6) / 1e6) * longitudeScale).rounded()),
                  y: Int(((Double(latE6) / 1e6 - location.lat) * Self.meters).rounded()))
    }

    func location(_ point: GridPoint) -> Geo {
        Geo(lat: Double(latE6) / 1e6 - Double(point.y) / Self.meters,
            lon: Double(lonE6) / 1e6 + Double(point.x) / longitudeScale)
    }
}

public struct MapLine: Codable, Sendable {
    public enum Kind: Int, Codable, Sendable { case path = 1, street, water, major }
    public let kind: Kind
    public let points: [GridPoint]
}

public struct Cue: Codable, Sendable {
    public enum Direction: Int, Codable, Sendable { case left = 1, right, back }
    public let index: Int
    public let turn: Direction
}

public struct Trail: Codable, Sendable {
    public let name: String
    let origin: Projection
    public let points: [GridPoint]
    public let cues: [Cue]
    public private(set) var lines: [MapLine]
    public var length: Double {
        zip(points,points.dropFirst()).reduce(0) { $0 + $1.0.distance($1.1) }
    }
    public var hasDetail: Bool { !lines.isEmpty }
    public static let maxBytes = 18_000
    public static let partSize = 900

    public static func readGPX(_ data: Data, named name: String) throws -> Trail {
        try Trail(track: GPX.read(data), name: name)
    }

    init(track: [Geo], name: String) throws {
        guard track.count >= 2 else { throw TrailError.tooShort }
        guard track.count <= 30_000 else { throw TrailError.oversized }
        guard track.allSatisfy(\.valid) else { throw TrailError.invalidPoint }
        let latitude = track.map(\.lat), longitude = track.map(\.lon)
        let lat = (latitude.min()! + latitude.max()!) * 500_000
        let lon = (longitude.min()! + longitude.max()!) * 500_000
        let origin = Projection(latE6: Int(lat.rounded()), lonE6: Int(lon.rounded()))
        var raw: [GridPoint] = []
        for location in track {
            let point = origin.point(location)
            guard point.valid else { throw TrailError.tooWide }
            if raw.last != point { raw.append(point) }
        }
        guard raw.count >= 2 else { throw TrailError.tooShort }
        var points: [GridPoint] = []
        for tolerance in [2.5, 4, 6, 9, 12, 16] {
            points = try Self.simplify(raw, tolerance: tolerance)
            if points.count <= 640 { break }
        }
        guard points.count <= 640 else { throw TrailError.tooDetailed }
        let cues = Self.turns(points)
        guard cues.count <= 160 else { throw TrailError.tooDetailed }
        self.origin = origin
        self.points = points
        self.cues = cues
        self.lines = []
        let latin = name.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en"))
        let safe = String(latin.unicodeScalars.filter { (32...126).contains($0.value) }).trimmingCharacters(in: .whitespaces)
        self.name = safe.isEmpty ? "My route" : String(safe.prefix(20))
        guard length >= 20 else { throw TrailError.tooShort }
        guard length <= 160_000 else { throw TrailError.tooWide }
    }

    /// Iterative Douglas-Peucker keeps the first/last point and significant
    /// bends. Bound work for pathological pasted or imported tracks.
    static func simplify(_ path: [GridPoint], tolerance: Double) throws -> [GridPoint] {
        guard path.count > 2 else { return path }
        var retain = [Bool](repeating: false, count: path.count)
        retain[0] = true
        retain[path.count - 1] = true
        var stack = [(0, path.count - 1)]
        var work = 0
        while let (a, b) = stack.popLast() {
            try Task.checkCancellation()
            guard b > a + 1 else { continue }
            var far = tolerance * tolerance
            var best = a
            work += b - a
            if work > 3_000_000 { throw TrailError.tooDetailed }
            for i in (a+1)..<b {
                let d = path[i].squaredDistance(to: path[a], path[b])
                if d > far { best = i; far = d }
            }
            if best != a {
                retain[best] = true
                stack.append((a, best))
                stack.append((best, b))
            }
        }
        return path.indices.compactMap { retain[$0] ? path[$0] : nil }
    }

    static func turns(_ route: [GridPoint]) -> [Cue] {
        guard route.count >= 3 else { return [] }
        var along = [0.0]
        for i in 1..<route.count { along.append(along[i-1] + route[i-1].distance(route[i])) }
        var chosen: [(Cue, Double)] = []
        for i in 1..<(route.count - 1) {
            var a = i - 1, b = i + 1
            while a > 0 && along[i] - along[a] < 15 { a -= 1 }
            while b < route.count-1 && along[b] - along[i] < 15 { b += 1 }
            let p = route[i]
            let dx = Double(p.x - route[a].x), dy = Double(p.y - route[a].y)
            let ex = Double(route[b].x - p.x), ey = Double(route[b].y - p.y)
            guard hypot(dx, dy) >= 7, hypot(ex, ey) >= 7 else { continue }
            let angle = atan2(dx * ey - dy * ex, dx * ex + dy * ey) * 180 / .pi
            guard abs(angle) >= 42 else { continue }
            let turn: Cue.Direction = abs(angle) > 150 ? .back : angle > 0 ? .right : .left
            let next = Cue(index: i, turn: turn)
            if let previous = chosen.last, along[i] - along[previous.0.index] < 30, previous.0.turn == turn {
                if abs(angle) > previous.1 { chosen[chosen.count-1] = (next, abs(angle)) }
            } else { chosen.append((next, abs(angle))) }
        }
        return chosen.map(\.0)
    }

    public func addingMap(_ data: Data) throws -> Trail {
        var copy = self
        copy.lines = try MapDetail.read(data, course: self)
        if copy.lines.isEmpty { throw TrailError.noMap }
        return copy
    }

    public static func fromArchive(_ data: Data) throws -> Trail {
        guard data.count <= 500_000 else { throw TrailError.oversized }
        let trail = try JSONDecoder().decode(Trail.self, from: data)
        _ = try trail.encoded()
        return trail
    }

    public func encoded() throws -> Data {
        guard origin.valid, (1...20).contains(name.utf8.count), name.utf8.allSatisfy({ (32...126).contains($0) }),
              (2...640).contains(points.count), points.allSatisfy(\.valid),
              zip(points, points.dropFirst()).allSatisfy({ $0.0 != $0.1 }),
              (20...160000).contains(length), cues.count <= 160, lines.count <= 400,
              cues.allSatisfy({ (1..<(points.count - 1)).contains($0.index) }),
              zip(cues,cues.dropFirst()).allSatisfy({ $0.0.index < $0.1.index }) else {
            throw TrailError.damaged
        }
        var data = Data([0x57, 0x4c, 1, hasDetail ? 1 : 0])
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        func polyline(_ list: [GridPoint]) {
            for point in list { append(Int16(point.x)); append(Int16(point.y)) }
        }
        append(Int32(origin.latE6))
        append(Int32(origin.lonE6))
        append(UInt16(points.count))
        append(UInt16(cues.count))
        append(UInt16(lines.count))
        append(UInt8(name.utf8.count))
        data.append(contentsOf: name.utf8)
        polyline(points)
        for cue in cues { append(UInt16(cue.index)); append(UInt8(cue.turn.rawValue)) }
        for line in lines {
            guard (2...96).contains(line.points.count), line.points.allSatisfy(\.valid),
                  line.kind != .water || (line.points.count > 3 && line.points.count <= 60 && line.points.first == line.points.last) else {
                throw TrailError.damaged
            }
            append(UInt8(line.kind.rawValue))
            append(UInt16(line.points.count))
            polyline(line.points)
        }
        guard data.count <= Self.maxBytes else { throw TrailError.tooDetailed }
        return data
    }
}

public struct RoutePackage: Sendable {
    public let digest: String
    public let size: Int
    public let pieces: [String]

    public init(_ trail: Trail) throws {
        self.init(encoded: try trail.encoded())
    }

    public init(_ area: NearbyArea, names: Bool = false) throws {
        let bytes = try names ? area.encodedWithNames() : area.encoded()
        self.init(encoded: bytes)
    }

    private init(encoded data: Data) {
        digest = Data(SHA256.hash(data: data)).base64EncodedString()
        size = data.count
        pieces = stride(from: 0, to: data.count, by: Trail.partSize).map { start in
            data[start..<min(data.count, start+Trail.partSize)].base64EncodedString()
        }
    }
}
