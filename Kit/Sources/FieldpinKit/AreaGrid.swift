import Foundation

public enum AreaError: LocalizedError, Equatable {
    case invalid, empty, unavailable, outOfRange, storage

    public var errorDescription: String? {
        switch self {
        case .invalid: "We couldn’t read this map. Try another area."
        case .empty: "No streets or trails here. You can still follow your track."
        case .unavailable: "Map download failed. Check your internet connection and try again."
        case .outOfRange: "This area is outside map coverage."
        case .storage: "Couldn’t save the map. Check storage and try again."
        }
    }
}

struct AreaGrid: Sendable {
    struct Tile: Sendable, Hashable {
        let x: Int
        let y: Int
        var worldX: Int { (x + 16_384) % 16_384 }
    }

    let tiles: [Tile]
    let origin: Projection
    let radius: Int
    private let centerX: Double
    private let centerY: Double
    private let meters: Double

    // The only coordinates retained are on a fixed quarter-tile grid.
    // The service gets integer tile addresses for a 3 by 3 neighborhood.
    init(latitude: Double, longitude: Double) throws {
        guard latitude.isFinite, longitude.isFinite, abs(latitude) <= 84.9, abs(longitude) <= 180 else {
            throw AreaError.outOfRange
        }
        let x = (longitude + 180) * 16_384 / 360
        let y = (1 - asinh(tan(latitude * Double.pi / 180)) / Double.pi) * 8192
        let baseX = min(16_383, Int(x)), baseY = Int(y)
        centerX = (x * 4).rounded() / 4
        centerY = (y * 4).rounded() / 4
        let lat = atan(sinh(Double.pi * (1 - centerY / 8192))) * 180 / Double.pi
        let lon = centerX * 360 / 16_384 - 180
        origin = Projection(latE6: Int((lat * 1e6).rounded()), lonE6: Int((lon * 1e6).rounded()))
        meters = origin.longitudeScale * 360 / 16_384
        let margin = max(abs(centerX - Double(baseX) - 0.5), abs(centerY - Double(baseY) - 0.5))
        radius = min(2800, Int((1.5 - margin) * meters * 0.997))
        tiles = (-1...1).flatMap { dx in (-1...1).map { dy in Tile(x: baseX + dx, y: baseY + dy) } }
    }

    func project(_ tile: Tile, x: Int, y: Int, extent: Int) -> GridPoint {
        let a = Double(tile.x) + Double(x) / Double(extent)
        let b = Double(tile.y) + Double(y) / Double(extent)
        return GridPoint(x: Int(((a - centerX) * meters).rounded()),
                         y: Int(((b - centerY) * meters).rounded()))
    }
}

public enum NearbyMaps {
    private static let host = "https://tiles.openfreemap.org/planet"
    private static let agent = "Fieldpin/1.1 (https://github.com/bradleyseanf/fieldpin-ios)"

    private static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 16)
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        return request
    }

    static func version(_ data: Data) throws -> String {
        struct Document: Decodable { let tiles: [String] }
        let prefix = host + "/", suffix = "/{z}/{x}/{y}.pbf"
        guard data.count <= 256_000,
              let info = try? JSONDecoder().decode(Document.self, from: data),
              let first = info.tiles.first, first.hasPrefix(prefix), first.hasSuffix(suffix) else {
            throw AreaError.invalid
        }
        let token = first.dropFirst(prefix.count).dropLast(suffix.count)
        guard (1...80).contains(token.utf8.count), token.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 95
        }) else { throw AreaError.invalid }
        return String(token)
    }

    // Only called by a deliberate download gesture, never on app launch, during
    // a workout, in a background task or when the watch requests a saved area.
    public static func download(latitude: Double, longitude: Double,
                                progress: @escaping @Sendable (Int) async -> Void) async throws -> NearbyArea {
        let grid = try AreaGrid(latitude: latitude, longitude: longitude)
        do {
            let json = try await PrivateHTTP.load(request(URL(string: host)!), limit: 256_000)
            let root = try host + "/" + version(json) + "/14/"
            var candidates = AreaBuilder(grid: grid)
            var finished = 0
            for group in stride(from: 0, to: grid.tiles.count, by: 3) {
                try Task.checkCancellation()
                var batch: [AreaGrid.Tile: Data] = [:]
                let tiles = Array(grid.tiles[group...].prefix(3))
                try await withThrowingTaskGroup(of: (AreaGrid.Tile, Data).self) { tasks in
                    for tile in tiles {
                        tasks.addTask {
                            guard let url = URL(string: root + "\(tile.worldX)/\(tile.y).pbf") else {
                                throw AreaError.invalid
                            }
                            return (tile, try await PrivateHTTP.load(request(url), limit: 3_900_000))
                        }
                    }
                    for try await (tile, bytes) in tasks {
                        batch[tile] = bytes
                        finished += 1
                        await progress(finished)
                    }
                }
                for tile in tiles {
                    guard let data = batch[tile] else { throw AreaError.unavailable }
                    try candidates.add(data, at: tile)
                }
            }
            return try candidates.finish()
        } catch let error as AreaError { throw error }
        catch {
            try Task.checkCancellation()
            throw AreaError.unavailable
        }
    }
}
