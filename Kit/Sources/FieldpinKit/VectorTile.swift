import Foundation

// A bounded reader for the line and polygon subset of Mapbox Vector Tile 2.1.
// Raw tiles are short-lived. Only drawing coordinates and verified local names survive.
private struct Proto {
    let bytes: [UInt8]
    var index: Int
    let end: Int

    init(_ data: Data) throws {
        guard data.count <= 3_900_000 else { throw AreaError.invalid }
        bytes = Array(data)
        index = 0
        end = data.count
    }

    private init(_ bytes: [UInt8], _ start: Int, _ end: Int) {
        self.bytes = bytes
        index = start
        self.end = end
    }

    var more: Bool { index < end }

    mutating func word() throws -> Int {
        var value = 0
        for shift in stride(from: 0, through: 28, by: 7) {
            guard index < end else { throw AreaError.invalid }
            let b = Int(bytes[index])
            index += 1
            guard shift < 28 || b < 16 else { throw AreaError.invalid }
            value |= (b & 127) << shift
            if b < 128 { return value }
        }
        throw AreaError.invalid
    }

    mutating func delta() throws -> Int {
        let n = try word()
        return (n >> 1) ^ -(n & 1)
    }

    mutating func block() throws -> Proto {
        let size = try word()
        guard size <= end - index else { throw AreaError.invalid }
        defer { index += size }
        return Proto(bytes, index, index + size)
    }

    mutating func string() throws -> String {
        let data = try block()
        guard data.end - data.index <= 512 else { return "" }
        return String(decoding: bytes[data.index..<data.end], as: UTF8.self)
    }

    mutating func skip(_ key: Int) throws {
        guard key >= 8 else { throw AreaError.invalid }
        switch key & 7 {
        case 0:
            for _ in 0..<10 {
                guard index < end else { throw AreaError.invalid }
                index += 1
                if bytes[index - 1] < 128 { return }
            }
            throw AreaError.invalid
        case 1: index += 8
        case 2: _ = try block()
        case 5: index += 4
        default: throw AreaError.invalid
        }
        guard index <= end else { throw AreaError.invalid }
    }
}

struct VectorTile {
    struct Shape {
        let kind: MapLine.Kind
        let points: [GridPoint]
        let weight: Int
        let road: MapNames.Road
        let name: MapNames.Source
    }
    private(set) var labels: [Shape] = []
    private var commands = 0
    private var output: [Shape] = []
    private var featureCount = 0

    mutating func decode(_ data: Data, at tile: AreaGrid.Tile, for area: AreaGrid) throws -> [Shape] {
        self = VectorTile()
        var all = try Proto(data)
        var layers = 0
        while all.more {
            try Task.checkCancellation()
            let key = try all.word()
            if key == 26 {
                layers += 1
                guard layers <= 64 else { throw AreaError.invalid }
                try layer(try all.block(), tile: tile, area: area)
            } else { try all.skip(key) }
        }
        return output
    }

    private mutating func layer(_ input: Proto, tile: AreaGrid.Tile, area: AreaGrid) throws {
        var p = input
        var name = ""
        while p.more {
            let key = try p.word()
            if key == 10 { name = try p.string(); break }
            try p.skip(key)
        }
        let labelsOnly = name == "transportation_name"
        guard name == "water" || name == "transportation" || labelsOnly else { return }
        var keys: [String] = []
        var values: [String] = []
        var extent = 4096
        p = input
        while p.more {
            let key = try p.word()
            switch key {
            case 26:
                guard keys.count < 2048 else { throw AreaError.invalid }
                keys.append(try p.string())
            case 34:
                guard values.count < 32_768 else { throw AreaError.invalid }
                var value = try p.block()
                var text = ""
                while value.more {
                    let item = try value.word()
                    if item == 10 { text = try value.string() } else { try value.skip(item) }
                }
                values.append(text)
            case 40: extent = try p.word()
            default: try p.skip(key)
            }
        }
        guard (256...65_536).contains(extent) else { throw AreaError.invalid }
        p = input
        while p.more {
            let key = try p.word()
            if key == 18 {
                featureCount += 1
                guard featureCount < 65_536 else { throw AreaError.invalid }
                if featureCount % 128 == 0 { try Task.checkCancellation() }
                try feature(try p.block(), water: name == "water", labelsOnly: labelsOnly,
                            keys: keys, values: values, extent: extent, tile: tile, area: area)
            } else { try p.skip(key) }
        }
    }

    private mutating func feature(_ input: Proto, water: Bool, labelsOnly: Bool,
                                  keys: [String], values: [String], extent: Int, tile: AreaGrid.Tile, area: AreaGrid) throws {
        var p = input
        var type = 0
        var geometry: Proto?
        var road = ""
        var sub = ""
        var localName: String?
        var conflicting = false
        var hidden = false
        while p.more {
            let key = try p.word()
            switch key {
            case 18:
                var tags = try p.block()
                var count = 0
                while tags.more {
                    count += 1
                    let k = try tags.word(), v = try tags.word()
                    guard count <= 128, k < keys.count, v < values.count else { throw AreaError.invalid }
                    switch keys[k] {
                    case "name":
                        if let localName, localName != values[v] { conflicting = true }
                        localName = values[v]
                    case "class": road = values[v]
                    case "subclass": sub = values[v]
                    case "brunnel" where values[v] == "tunnel": hidden = true
                    case "access" where ["no", "private"].contains(values[v]): hidden = true
                    default: break
                    }
                }
            case 24: type = try p.word()
            case 34: geometry = try p.block()
            default: try p.skip(key)
            }
        }
        guard var path = geometry, type == (water ? 3 : 2), !hidden else { return }
        let kind: MapLine.Kind
        let weight: Int
        if water { kind = .water; weight = 5 }
        else {
            switch road {
            case "motorway", "trunk", "primary", "secondary", "tertiary": kind = .major; weight = 5
            case "minor", "residential", "unclassified", "living_street": kind = .street; weight = 4
            case "path", "pedestrian", "cycleway", "track", "footway", "steps", "bridleway":
                kind = .path
                weight = ["sidewalk", "crossing", "steps"].contains(sub) ? 1 : 4
            case "service": kind = .street; weight = 1
            default: return
            }
        }
        guard !labelsOnly || localName != nil else { return }
        let name = MapNames.Source(water ? nil : localName, conflicting: conflicting)
        let descriptor = MapNames.Road(category: road, subtype: sub)
        var x = 0, y = 0
        var points: [GridPoint] = []
        func flush(_ closed: Bool) throws {
            guard points.count >= (water ? 3 : 2), closed == water else { return }
            if closed, let first = points.first, first != points.last { points.append(first) }
            guard output.count + labels.count < 40_000 else { throw AreaError.invalid }
            let shape = Shape(kind: kind, points: points, weight: weight, road: descriptor, name: name)
            if labelsOnly { labels.append(shape) } else { output.append(shape) }
        }
        while path.more {
            let packed = try path.word()
            let op = packed & 7, n = packed >> 3
            commands += n
            guard n > 0, n <= 100_000, commands <= 350_000 else { throw AreaError.invalid }
            if op == 7 {
                guard n == 1, water else { throw AreaError.invalid }
                try flush(true)
                points = []
                continue
            }
            guard (op == 1 && n == 1) || (op == 2 && !points.isEmpty) else { throw AreaError.invalid }
            if op == 1 { try flush(false); points = [] }
            for _ in 0..<n {
                x += try path.delta()
                y += try path.delta()
                guard abs(x) <= 8 * extent, abs(y) <= 8 * extent else { throw AreaError.invalid }
                let point = area.project(tile, x: x, y: y, extent: extent)
                if points.last != point { points.append(point) }
            }
        }
        try flush(false)
    }
}
