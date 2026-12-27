import Accelerate
import Foundation

/// A native-resolution crop. On both Venu 4 sizes a five-pixel margin
/// around the display gives the JPEG encoder complete 16-pixel blocks.
public struct FinderShot: Sendable {
    let side: Int
    let y: [UInt8]
    let uv: [UInt8]
    public var display: Int { side - 10 }

    public init?(light: vImage_Buffer, color: vImage_Buffer, video: Bool, hd: Bool, display: Int) {
        guard display == 390 || display == 454,
              let crop = ViewfinderSampler.Planes.crop(y: light, uv: color),
              var image = crop.resized(display + 10) else { return nil }
        image.normalize(video: video, hd: hd)
        self.side = image.side
        self.y = image.y
        self.uv = image.uv
    }

    func scaled(_ size: Int) -> ViewfinderSampler.Planes? {
        y.withUnsafeBytes { yPtr in
            uv.withUnsafeBytes { uvPtr in
                let light = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: yPtr.baseAddress),
                                          height: UInt(side), width: UInt(side), rowBytes: side)
                let color = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: uvPtr.baseAddress),
                                          height: UInt(side / 2), width: UInt(side / 2), rowBytes: side)
                return ViewfinderSampler.Crop(y: light, uv: color).resized(size)
            }
        }
    }

    var span: Int { (side + 31) / 32 }

    func visible(_ i: Int, tile: Int = 32) -> Bool {
        let span = (side + tile - 1) / tile
        let dx = max(0, abs((i % span) * tile + tile / 2 - side / 2) - tile / 2)
        let dy = max(0, abs((i / span) * tile + tile / 2 - side / 2) - tile / 2)
        return dx * dx + dy * dy <= (side / 2 - 3) * (side / 2 - 3)
    }

    /// The opening image always fits on its own. No old pixels survive
    /// a scene cut, a changed view or a reference mismatch.
    func anchor(limit: Int) -> Data? {
        for (n, quality, higher) in [(192, 30, 44), (160, 46, 52), (144, 46, 52)] {
            guard let s = scaled(n),
                  let bytes = ViewfinderJPEG.packSharp(side: n, y: s.y, uv: s.uv, budget: limit, quality: quality)
            else { continue }
            if bytes.count * 8 >= limit * 7 { return bytes }
            return ViewfinderJPEG.packSharp(side: n, y: s.y, uv: s.uv, budget: limit, quality: higher) ?? bytes
        }
        return nil
    }

    /// One atlas per transfer. Each square is taken directly from the
    /// current camera crop, with no resizing or motion synthesis.
    func atlas(positions: [Int], limit: Int, quality: Int = 70, regional: Bool = false) -> Data? {
        guard !positions.isEmpty, positions.count <= (regional ? 169 : 49) else { return nil }
        let tile = regional ? 16 : 32
        let span = (side + tile - 1) / tile
        let columns = max(64 / tile, Int(ceil(sqrt(Double(positions.count)))))
        let n = columns * tile
        var out = ViewfinderSampler.Planes(side: n)
        // Regional atlases use -1 for an unused JPEG block. Weight each
        // occupied block by its destination on the display.
        var weights = regional ? [Float](repeating: 1, count: columns * columns) : nil
        for (order, pos) in positions.enumerated() where pos >= 0 {
            let x = pos % span * tile, y0 = pos / span * tile
            if regional {
                let dx = Double(x + 8 - side / 2), dy = Double(y0 + 8 - side / 2)
                let radius = (dx * dx + dy * dy) * 4 / Double(side * side)
                weights?[order] = Float(1 + 2.7 * max(0, 1 - 2 * radius))
            }
            let u = order % columns * tile, v = order / columns * tile
            let len = min(tile, side - x)
            let height = min(tile, side - y0)
            for j in 0..<height {
                let a = (y0 + j) * side + x, b = (v + j) * n + u
                out.y[b..<b + len] = y[a..<a + len]
                if j.isMultiple(of: 2) {
                    let a = (y0 + j) / 2 * side + x, b = (v + j) / 2 * n + u
                    out.uv[b..<b + len] = uv[a..<a + len]
                }
            }
        }
        return ViewfinderJPEG.packSharp(side: n, y: out.y, uv: out.uv,
                                         budget: limit, quality: quality, atlas: true, weights: weights)
    }

    func priority(_ pos: Int, tile: Int = 32) -> (rank: Int, energy: Int) {
        let span = (side + tile - 1) / tile
        let x = pos % span * tile, top = pos / span * tile
        let dx = x + tile / 2 - side / 2, dy = top + tile / 2 - side / 2
        let radius = (dx * dx + dy * dy) * 1000 / (side * side / 4)
        var edges = 0, count = 0
        for j in stride(from: top + 1, to: min(top + tile, side), by: 2) {
            for i in stride(from: x + 1, to: min(x + tile, side), by: 2) {
                let p = j * side + i
                let a = Int(y[p])
                edges += abs(a - Int(y[p - 1])) + abs(a - Int(y[p - side]))
                count += 1
            }
        }
        let energy = edges / max(1, count)
        return (min(440, energy * 28) - radius, energy)
    }
}

/// Register the full camera image, then check the pixels actually retained
/// by the watch before deciding which areas need to be replaced.
public struct FinderCanvas: Sendable {
    public static let limit = ViewfinderJPEG.finderLimit
    public private(set) var serial: Int = 0
    private var pixels: Mosaic?
    private var registration: Registration?
    public init() {}

    // The displayed mosaic acquires blank corners during a pan. A separate
    // camera reference preserves the perimeter needed to recognize motion.
    // Measure against this fixed image for several transfers so fractional
    // pans accumulate before rounding to integer display coordinates.
    private struct Registration: Sendable {
        var key: FinderMotion.Reference
        var latest: [UInt8]?
        var x = 0, y = 0

        mutating func offset(to shot: FinderShot) -> (x: Int, y: Int)? {
            guard let absolute = key.offset(to: shot.y) else { return nil }
            let dx = absolute.x - x, dy = absolute.y - y
            guard max(abs(dx), abs(dy)) <= shot.side / 4 else { return nil }
            return (dx, dy)
        }

        mutating func track(_ shot: FinderShot) -> (x: Int, y: Int)? {
            if let move = offset(to: shot) { return move }
            // A long pan can leave the key's search range while the last
            // transmitted camera image still provides a close match.
            guard let latest else { return nil }
            self = Registration(key: .init(latest, side: shot.side))
            return offset(to: shot)
        }

        mutating func advance(to shot: FinderShot, by move: (x: Int, y: Int)?) {
            if let move {
                x += move.x
                y += move.y
                if max(abs(x), abs(y)) < shot.side / 6 {
                    latest = shot.y
                    return
                }
            }
            self = Registration(key: .init(shot.y, side: shot.side))
        }
    }

    struct Mosaic: Sendable {
        // Keep the chroma alongside each luma sample. The watch translates
        // decoded pixels one at a time. Shifting a subsampled UV plane would
        // lose half a chroma sample on every odd-pixel pan.
        private struct Pixel: Sendable {
            let y: UInt8, u: UInt8, v: UInt8
            // 0 outside the transmitted area, 1 opening image, 2 native detail.
            let coverage: UInt8

            static let blank = Pixel(y: 0, u: 128, v: 128, coverage: 0)
        }

        let side: Int
        private var pixels: [Pixel]

        init(_ shot: FinderShot) {
            side = shot.side
            pixels = Array(repeating: .blank, count: side * side)
            let center = side / 2
            for row in 0..<side {
                let dy = row - center
                let dx = Int(sqrt(Double(center * center - dy * dy)))
                copy(shot, row: row, from: center - dx, to: min(side, center + dx + 1), coverage: 1)
            }
        }

        private mutating func copy(_ shot: FinderShot, row: Int, from start: Int, to end: Int, coverage: UInt8) {
            let uv = row / 2 * side
            for x in start..<end {
                let p = row * side + x, c = uv + (x & ~1)
                pixels[p] = Pixel(y: shot.y[p], u: shot.uv[c], v: shot.uv[c + 1], coverage: coverage)
            }
        }

        mutating func move(_ x: Int, _ y: Int) {
            guard x != 0 || y != 0 else { return }
            var moved = Array(repeating: Pixel.blank, count: pixels.count)
            let length = side - abs(x)
            for row in max(0, y)..<min(side, side + y) {
                let a = (row - y) * side + max(0, -x)
                let b = row * side + max(0, x)
                moved[b..<b+length] = pixels[a..<a+length]
            }
            pixels = moved
        }

        mutating func paint(_ pos: Int, from shot: FinderShot, tile: Int = 32) {
            let span = (side + tile - 1) / tile
            let x = pos % span * tile, top = pos / span * tile
            for row in top..<min(side, top + tile) {
                copy(shot, row: row, from: x, to: min(side, x + tile), coverage: 2)
            }
        }

        func lumaSum(_ i: Int) -> Int {
            Int(pixels[i].y) + Int(pixels[i+1].y) + Int(pixels[i+side].y) + Int(pixels[i+side+1].y)
        }

        // The watch reads all motion rectangles from the same previous
        // canvas, even if their source rectangles overlap.
        mutating func move(_ pos: Int, from prior: Mosaic, x: Int, y: Int) {
            let span = (side + 31) / 32
            let left = pos % span * 32, top = pos / span * 32
            for row in top..<min(side, top + 32) {
                for col in left..<min(side, left + 32) {
                    let u = col - x, v = row - y
                    pixels[row * side + col] = u >= 0 && u < side && v >= 0 && v < side
                        ? prior.pixels[v * side + u] : .blank
                }
            }
        }

        // For every visible square, compare luma and chroma to the actual
        // reference. Require a fresh tile for new edges and moving subjects.
        func inspect(_ pos: Int, _ source: FinderShot, tile: Int = 32, regional: Bool = false) -> Int {
            let span = (side + tile - 1) / tile
            let x = pos % span * tile, top = pos / span * tile
            let center = side / 2, radius = (center - 2) * (center - 2)
            var coarse = 0, n = 0, changed = 0, drift = 0, light = 0, color = 0
            for j in stride(from: top, to: min(top+tile,side), by: 2) {
                let dy = j - center
                for i in stride(from: x, to: min(x+tile,side), by: 2) {
                    let dx = i - center
                    if dx * dx + dy * dy > radius { continue }
                    let p = j * side + i
                    let a = pixels[p], b = pixels[p+1], c = pixels[p+side], d = pixels[p+side+1]
                    let coverage = min(a.coverage, b.coverage, c.coverage, d.coverage)
                    if coverage == 0 { return 2 }
                    if coverage == 1 { coarse += 1 }
                    n += 1
                    let delta = Int(source.y[p]) - Int(a.y)
                    let magnitude = abs(delta)
                    // Suppress uncorrelated sensor noise in the regional
                    // average. The peak check below still sees every pixel.
                    let level = regional
                        ? (delta + Int(source.y[p+1]) - Int(b.y) + Int(source.y[p+side]) - Int(c.y)
                           + Int(source.y[p+side+1]) - Int(d.y)) / 4
                        : delta
                    drift += level
                    light += min(32, abs(level))
                    let k = (j / 2) * side + i
                    let u = (Int(a.u) + Int(b.u) + Int(c.u) + Int(d.u) + 2) / 4
                    let v = (Int(a.v) + Int(b.v) + Int(c.v) + Int(d.v) + 2) / 4
                    let chroma = abs(Int(source.uv[k]) - u) + abs(Int(source.uv[k+1]) - v)
                    color += min(44,chroma)
                    if magnitude > 30 || chroma > 35 {
                        changed += 1
                        if changed >= (tile == 16 ? 4 : 8) { return 2 }
                    }
                    // High contrast is enough evidence even on a narrow
                    // remnant at the edge of a tile.
                    let peak = max(magnitude, abs(Int(source.y[p+1]) - Int(b.y)),
                                   abs(Int(source.y[p+side]) - Int(c.y)),
                                   abs(Int(source.y[p+side+1]) - Int(d.y)))
                    if peak > (regional ? 64 : 86) || chroma > 54 { return 2 }
                    if regional {
                        let cb = Int(source.uv[k]), cr = Int(source.uv[k+1])
                        if abs(cb - Int(a.u)) + abs(cr - Int(a.v)) > 64 ||
                            abs(cb - Int(b.u)) + abs(cr - Int(b.v)) > 64 ||
                            abs(cb - Int(c.u)) + abs(cr - Int(c.v)) > 64 ||
                            abs(cb - Int(d.u)) + abs(cr - Int(d.v)) > 64 { return 2 }
                    }
                }
            }
            if n == 0 { return 0 }
            if light > 10 * n || abs(drift) > 7 * n || color > 16 * n || changed * 15 > n { return 2 }
            return coarse > 0 ? 1 : 0
        }
    }

    private mutating func open(_ shot: FinderShot) -> Data? {
        guard let scan = shot.anchor(limit: Self.limit - 3) else { return nil }
        pixels = Mosaic(shot)
        registration = Registration(key: .init(shot.y, side: shot.side))
        serial = serial % 65_535 + 1
        var frame = Data([3, UInt8(serial >> 8), UInt8(serial & 255)])
        frame.append(scan)
        return frame
    }

    private func positions(from canvas: Mosaic, to shot: FinderShot, panning: Bool) -> [Int]? {
        var required = [Int]()
        var extra = [(tile: Int, rank: Int)]()
        var complexity = 0
        for pos in 0..<shot.span * shot.span where shot.visible(pos) {
            let status = canvas.inspect(pos,shot)
            if status == 0 { continue }
            let p = shot.priority(pos)
            complexity += p.energy
            if status == 2 {
                required.append(pos)
                if required.count > 49 { return nil }
            } else { extra.append((pos,p.rank)) }
        }
        extra.sort { $0.rank == $1.rank ? $0.tile < $1.tile : $0.rank > $1.rank }
        // Keep the most detailed squares within a fair share of the
        // packet. A stable composition progressively fills in from here.
        let mean = complexity / max(1,required.count+extra.count)
        var cap = mean > 25 ? 9 : mean > 12 ? 16 : mean > 6 ? 25 : mean > 2 ? 36 : 49
        if panning { cap = min(cap,25) }
        return (required + extra.prefix(max(0,cap-required.count)).map(\.tile)).sorted()
    }

    private func trajectory(_ samples: [FinderShot], from initial: Registration, side: Int,
                            x: Int, y: Int) -> [(Int,Int)] {
        let length = x*x + y*y
        guard length >= 16 else { return [] }
        var anchor = initial
        var points = [(Int,Int)]()
        var progress = 0
        // Use only observed positions along a single, well supported pan.
        for sample in samples.suffix(4) where sample.side == side {
            guard let move = anchor.offset(to: sample) else { continue }
            let px = move.x, py = move.y
            let distance = px*x + py*y
            guard distance > progress && distance < length,
                  abs(px*y - py*x) <= 2*(abs(x)+abs(y)),
                  (min(0,x)...max(0,x)).contains(px), (min(0,y)...max(0,y)).contains(py)
            else { continue }
            progress = distance
            points.append((px,py))
        }
        return points
    }

    /// Call on a copy, then commit it only if the packet is still current.
    /// Enable regional updates only for a receiver that accepts kind 4.
    public mutating func next(_ shot: FinderShot, recent: [FinderShot] = [], regional: Bool = false) -> Data? {
        guard let prior = pixels, prior.side == shot.side, var tracker = registration else { return open(shot) }
        let detected = tracker.track(shot)
        // Static low-contrast scenes need no movement assumption. Validate
        // all changed squares even when no reliable global shift exists.
        let x = detected?.x ?? 0, y = detected?.y ?? 0
        var next = prior
        next.move(x,y)
        let panning = x != 0 || y != 0
        guard let positions = positions(from: next, to: shot, panning: panning) else {
            // Only try local motion when a regular update would reset the
            // entire image. A failed attempt never changes the reference.
            guard regional,
                  let result = FinderRegions.update(shot, from: prior, serial: serial, x: x, y: y)
            else { return open(shot) }
            pixels = result.canvas
            registration = Registration(key: .init(shot.y, side: shot.side))
            serial = serial % 65_535 + 1
            return result.data
        }
        let steps = trajectory(recent, from: tracker, side: shot.side, x: x, y: y)
        var header = Data([2, UInt8(serial >> 8), UInt8(serial & 255), UInt8(x + 128), UInt8(y + 128),
                           UInt8(steps.count), UInt8(positions.count)])
        for (px,py) in steps { header.append(UInt8(px+128)); header.append(UInt8(py+128)) }
        if !positions.isEmpty {
            header.append(contentsOf: positions.map { UInt8($0) })
            guard let data = shot.atlas(positions: positions, limit: Self.limit - header.count) else { return open(shot) }
            header.append(data)
            for pos in positions { next.paint(pos, from: shot) }
        }
        pixels = next
        tracker.advance(to: shot, by: detected)
        registration = tracker
        serial = serial % 65_535 + 1
        return header
    }
}
