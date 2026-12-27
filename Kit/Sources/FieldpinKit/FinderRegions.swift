import Foundation

/// Optional fallback for a rotating camera or independently moving subjects.
/// Send bounded translations of the prior canvas and replace any unresolved
/// detail with native 16-pixel JPEG blocks. All decisions use the raw camera
/// samples corresponding to pixels retained by the receiver.
enum FinderRegions {
    private struct Vector: Equatable {
        var x: Int, y: Int
        func distance(_ q: Vector) -> Int { abs(x - q.x) + abs(y - q.y) }
    }

    // Rectangle positions and lengths are in 32-pixel units. Always read from
    // the previous immutable bitmap. Clipped draws cannot overlap one another.
    private struct Rect {
        var pos: Int
        var width: Int, height: Int
        var shift: Vector
    }

    private struct Plan {
        let base: Vector
        let moves: [Rect]
        let status: [UInt8]
    }

    // The watch pays much more for a clipped copy of its previous full bitmap
    // than for a small JPEG atlas copy. Price each rectangle once, independent
    // of area. Group only when all unpredicted detail can be replaced.
    private static func plan(
        _ field: [Vector?], _ shot: FinderShot, previous: FinderCanvas.Mosaic,
        local: FinderCanvas.Mosaic, base: Vector
    ) -> Plan? {
        let span = shot.span
        let grid = shot.side / 16
        let stride = span + 1
        let count = stride * stride
        var votes = [Int](repeating: 0, count: 49 * 49)
        for case let v? in field { votes[(v.y + 24) * 49 + v.x + 24] += 1 }
        let ranked = votes.indices.filter { votes[$0] > 0 }.sorted {
            votes[$0] == votes[$1] ? $0 < $1 : votes[$0] > votes[$1]
        }
        guard !ranked.isEmpty else { return nil }
        let shifts = [base] + ranked.prefix(11).map { Vector(x: $0 % 49 - 24, y: $0 / 49 - 24) }
        let localIndex = shifts.count
        var prefix = [Int](repeating: 0, count: count * (shifts.count + 1))
        var status = [UInt8](repeating: 0, count: grid * grid * (shifts.count + 1))
        var background = 0
        var cheapest = Int.max

        // Score each candidate exactly once. Its summed-area table gives
        // the cost of a rectangle from four entries. The last table retains
        // less frequent shifts shared by every cell in a rectangle.
        for k in 0...localIndex {
            var canvas = k == localIndex ? local : previous
            if k != localIndex { canvas.move(shifts[k].x, shifts[k].y) }
            let level = k * count
            for row in 0..<span {
                var running = 0
                for col in 0..<span {
                    let preferred = field[row * span + col] ?? base
                    let mismatch = k == localIndex ? 0 : min(4, shifts[k].distance(preferred))
                    for y in row * 2..<min(grid, row * 2 + 2) {
                        for x in col * 2..<min(grid, col * 2 + 2) {
                            let part = y * grid + x
                            guard shot.visible(part, tile: 16) else { continue }
                            let value = canvas.inspect(part, shot, tile: 16, regional: true)
                            status[k * grid * grid + part] = UInt8(value)
                            running += value == 2 ? 32 : mismatch + value
                        }
                    }
                    let end = level + (row + 1) * stride + col + 1
                    prefix[end] = running + prefix[end - stride]
                }
            }
            let full = prefix[level + count - 1]
            if k != localIndex, abs(shifts[k].x) <= 12, abs(shifts[k].y) <= 12, full < cheapest {
                background = k
                cheapest = full
            }
        }

        // A rectangle of identical local choices can also be priced as
        // a whole even if its shift is rare across the rest of the image.
        var right = [Int](repeating: 1, count: field.count)
        for pos in field.indices.reversed() where pos % span < span - 1 && field[pos] == field[pos + 1] {
            right[pos] = 1 + right[pos + 1]
        }
        func uniform(_ start: Int, _ w: Int, _ h: Int) -> Bool {
            if right[start] < w { return false }
            for row in 1..<h {
                let pos = start + row * span
                if right[pos] < w || field[pos] != field[start] { return false }
            }
            return true
        }

        // Each rectangle either has one displacement or a horizontal or
        // vertical split. A price table indexed by opposite corners bounds
        // the search to at most 14,400 rectangles on a 454-pixel screen.
        // Even the worst single background choice costs at most
        // 29*29*32. An explicit split cannot increase this bound.
        var price = [Int32](repeating: 0, count: count * count)
        var choice = [Int8](repeating: 0, count: count * count)
        func solve(_ penalty: Int) -> Plan {
            for h in 1...span {
                for w in 1...span {
                    for y in 0...(span - h) {
                        for x in 0...(span - w) {
                            let a = y * stride + x
                            let b = a + w
                            let c = a + h * stride
                            let d = c + w
                            let slot = a * count + d
                            var best = Int.max
                            var tag = 0
                            let limit = uniform(y * span + x, w, h) ? localIndex + 1 : localIndex
                            for k in 0..<limit {
                                let i = k * count
                                let score =
                                    prefix[i + d] - prefix[i + b] - prefix[i + c] + prefix[i + a]
                                    + (k == background ? 0 : penalty)
                                if score < best {
                                    best = score
                                    tag = k
                                }
                            }
                            if best > penalty {
                                for cut in 1..<w {
                                    let score = Int(price[slot - w + cut]) + Int(price[slot + cut * count])
                                    if score < best {
                                        best = score
                                        tag = -cut
                                    }
                                }
                                for cut in 1..<h {
                                    let score =
                                        Int(price[slot - (h - cut) * stride])
                                        + Int(price[slot + cut * stride * count])
                                    if score < best {
                                        best = score
                                        tag = -16 - cut
                                    }
                                }
                            }
                            price[slot] = Int32(best)
                            choice[slot] = Int8(tag)
                        }
                    }
                }
            }
            // Nonnegative tags name a shift. Negative tags hold a cut
            // distance, with 16 added for a horizontal cut.
            var moves = [Rect]()
            var output = [UInt8](repeating: 0, count: grid * grid)
            func collect(_ x: Int, _ y: Int, _ w: Int, _ h: Int) {
                let a = y * stride + x
                let d = a + h * stride + w
                let tag = Int(choice[a * count + d])
                if tag < 0 {
                    if tag > -16 {
                        collect(x, y, -tag, h)
                        collect(x - tag, y, w + tag, h)
                    } else {
                        let cut = -tag - 16
                        collect(x, y, w, cut)
                        collect(x, y + cut, w, h - cut)
                    }
                    return
                }
                let pos = y * span + x
                if tag != background {
                    let v = tag == localIndex ? (field[pos] ?? base) : shifts[tag]
                    moves.append(Rect(pos: pos, width: w, height: h, shift: v))
                }
                for j in y * 2..<min(grid, (y + h) * 2) {
                    for i in x * 2..<min(grid, (x + w) * 2) {
                        let p = j * grid + i
                        output[p] = status[tag * grid * grid + p]
                    }
                }
            }
            collect(0, 0, span, span)
            moves.sort { $0.pos < $1.pos }
            return Plan(base: shifts[background], moves: moves, status: output)
        }

        // One fresh 16px cell costs 32 in this model. Initially prefer
        // a single old-bitmap draw to about 2.4 fresh cells. Tighten the
        // draw budget or favor more motion if the atlas would not fit.
        let first = 76
        let cap = 30
        var plan = solve(first)
        var high = 140
        var low = 28
        var tariff = first
        for _ in 0..<3 {
            if plan.moves.count > cap {
                low = tariff
            } else if plan.status.filter({ $0 == 2 }).count > 169 {
                high = tariff
            } else {
                break
            }
            tariff = (low + high) / 2
            plan = solve(tariff)
        }
        return plan.moves.isEmpty || plan.moves.count > cap ? nil : plan
    }

    private struct Region {
        let position: Int
        let w: Int, h: Int
        var origin = 0
    }

    // Group neighboring 16-pixel updates and pack the groups into a square.
    // If fragmentation prevents a fit, split one group and retry its parts.
    private static func packed(_ targets: [Int], grid: Int) -> ([Region], [Int]) {
        guard !targets.isEmpty else { return ([], []) }
        let cols = max(4, Int(ceil(sqrt(Double(targets.count)))))
        var active = [Bool](repeating: false, count: grid * grid)
        for i in targets { active[i] = true }
        var pending = [Region]()
        for i in targets where active[i] {
            let x = i % grid
            let y = i / grid
            var best = Region(position: i, w: 1, h: 1)
            var limit = min(8, grid - x)
            for dy in 0..<min(8, grid - y) {
                var width = 0
                while width < limit && active[i + dy * grid + width] { width += 1 }
                if width == 0 { break }
                if width * (dy + 1) > best.w * best.h { best = Region(position: i, w: width, h: dy + 1) }
                limit = width
            }
            for row in 0..<best.h { for col in 0..<best.w { active[i + row * grid + col] = false } }
            pending.append(best)
        }
        pending.sort { $0.w * $0.h == $1.w * $1.h ? $0.position > $1.position : $0.w * $0.h < $1.w * $1.h }
        var output = [Region]()
        var order = [Int](repeating: -1, count: cols * cols)
        outer: while var r = pending.popLast() {
            search: for i in order.indices
            where order[i] < 0 && i % cols + r.w <= cols && i / cols + r.h <= cols {
                for dy in 0..<r.h {
                    for dx in 0..<r.w where order[i + dy * cols + dx] >= 0 { continue search }
                }
                for dy in 0..<r.h {
                    for dx in 0..<r.w { order[i + dy * cols + dx] = r.position + dy * grid + dx }
                }
                r.origin = i
                output.append(r)
                continue outer
            }
            if r.w > r.h {
                let a = r.w / 2
                pending.append(Region(position: r.position + a, w: r.w - a, h: r.h))
                pending.append(Region(position: r.position, w: a, h: r.h))
            } else {
                let a = r.h / 2
                pending.append(Region(position: r.position + a * grid, w: r.w, h: r.h - a))
                pending.append(Region(position: r.position, w: r.w, h: a))
            }
        }
        return (output, order)
    }

    private struct Sample {
        let index: Int, column: Int, luma: Int
    }

    // Coarse-to-fine search over four-pixel sums. A preference
    // for neighboring shifts encourages contiguous output rectangles.
    private static func vector(
        _ pos: Int, _ shot: FinderShot, _ prior: FinderCanvas.Mosaic, base: Vector, left: Vector?,
        above: Vector?
    ) -> Vector {
        let side = shot.side
        var points = [Sample]()
        points.reserveCapacity(64)
        let sx = (pos % shot.span) * 32
        let sy = (pos / shot.span) * 32
        let radius = side / 2 - 4
        for y in stride(from: sy + 1, to: min(side - 2, sy + 32), by: 4) {
            let dy = y - side / 2
            for x in stride(from: sx + 1, to: min(side - 2, sx + 32), by: 4) {
                let dx = x - side / 2
                guard dx * dx + dy * dy < radius * radius else { continue }
                let p = y * side + x
                points.append(
                    .init(
                        index: p, column: x,
                        luma: Int(shot.y[p]) + Int(shot.y[p + 1]) + Int(shot.y[p + side])
                            + Int(shot.y[p + side + 1])))
            }
        }
        if points.isEmpty { return left ?? above ?? base }

        @inline(__always) func cost(_ v: Vector, coarse: Bool) -> Int {
            let offset = v.y * side + v.x
            let border = sx - v.x < 0 || sy - v.y < 0 || sx + 32 - v.x > side || sy + 32 - v.y > side
            var result = 0
            let step = coarse ? 3 : 1
            for j in stride(from: 0, to: points.count, by: step) {
                let pt = points[j]
                let p = pt.index - offset
                if border
                    && (p < 0 || p + side + 1 >= side * side || pt.column - v.x < 0
                        || pt.column - v.x + 1 >= side)
                {
                    result += 176
                    continue
                }
                let sum = prior.lumaSum(p)
                result += min(176, abs(sum - pt.luma))
            }
            let distance = min(v.distance(left ?? base), v.distance(above ?? base), v.distance(base))
            let penalty = distance == 0 ? 0 : 4 + min(distance * 2, 14)
            return result * step + (penalty * points.count) + (v.distance(base) * points.count) / 8
        }
        var coarse = base
        var best = cost(base, coarse: true)
        for y in stride(from: -10, through: 10, by: 2) {
            for x in stride(from: -10, through: 10, by: 2) {
                let v = Vector(x: x + base.x, y: y + base.y)
                let error = cost(v, coarse: true)
                if error < best {
                    best = error
                    coarse = v
                }
            }
        }
        // Search farther only for larger displacements or a poor match.
        // Leave two pixels for the final search within the wire limit of 24.
        if best > points.count * 20 || max(abs(coarse.x - base.x), abs(coarse.y - base.y)) >= 10 {
            for y in stride(from: -20, through: 20, by: 4) {
                for x in stride(from: -20, through: 20, by: 4) where max(abs(x), abs(y)) > 10 {
                    let v = Vector(x: base.x + x, y: base.y + y)
                    guard max(abs(v.x), abs(v.y)) <= 22 else { continue }
                    let error = cost(v, coarse: true)
                    if error < best {
                        best = error
                        coarse = v
                    }
                }
            }
        }
        var result = base
        best = cost(base, coarse: false)
        for v in [left, above].compactMap({ $0 }) {
            let error = cost(v, coarse: false)
            if error < best {
                best = error
                result = v
            }
        }
        for y in (coarse.y - 2)...(coarse.y + 2) {
            for x in (coarse.x - 2)...(coarse.x + 2) {
                let v = Vector(x: x, y: y)
                let error = cost(v, coarse: false)
                if error < best {
                    best = error
                    result = v
                }
            }
        }
        return result
    }

    // First try the base shift and neighboring shifts. Any independently
    // selected displacement must pass the same full-resolution checks.
    static func update(_ shot: FinderShot, from previous: FinderCanvas.Mosaic, serial: Int, x: Int, y: Int)
        -> (data: Data, canvas: FinderCanvas.Mosaic)?
    {
        var base = Vector(x: x, y: y)
        guard abs(base.x) <= 12, abs(base.y) <= 12 else { return nil }
        var canvas = previous
        canvas.move(base.x, base.y)
        let grid = shot.side / 16
        let span = shot.span
        var field = [Vector?](repeating: nil, count: span * span)
        var required = [Int]()
        var extra = [(pos: Int, score: Int)]()
        for pos in field.indices where shot.visible(pos) {
            var status = canvas.inspect(pos, shot, regional: true)
            let left = pos % span > 0 ? field[pos - 1] : nil
            let up = pos >= span ? field[pos - span] : nil
            if status == 2 {
                if let v = left {
                    canvas.move(pos, from: previous, x: v.x, y: v.y)
                    status = canvas.inspect(pos, shot, regional: true)
                    field[pos] = v
                }
                if status == 2, let v = up, v != left {
                    canvas.move(pos, from: previous, x: v.x, y: v.y)
                    status = canvas.inspect(pos, shot, regional: true)
                    field[pos] = v
                }
                if status == 2 {
                    let v = vector(pos, shot, previous, base: base, left: left, above: up)
                    canvas.move(pos, from: previous, x: v.x, y: v.y)
                    field[pos] = v == base ? nil : v
                }
            }
        }
        guard let plan = plan(field, shot, previous: previous, local: canvas, base: base) else { return nil }
        base = plan.base
        let rects = plan.moves
        for (part, need) in plan.status.enumerated() {
            if need == 2 {
                required.append(part)
                if required.count > 169 { return nil }
            } else if need == 1 {
                extra.append((part, shot.priority(part, tile: 16).rank))
            }
        }
        canvas = previous
        canvas.move(base.x, base.y)
        for rect in rects {
            for j in 0..<rect.height {
                for i in 0..<rect.width {
                    canvas.move(rect.pos + j * span + i, from: previous, x: rect.shift.x, y: rect.shift.y)
                }
            }
        }
        extra.sort { $0.score == $1.score ? $0.pos < $1.pos : $0.score > $1.score }
        // Use spare capacity to fill native detail near the center.
        let chosen = (required + extra.prefix(max(0, 49 - required.count)).map(\.pos)).sorted()
        let (regions, order) = packed(chosen, grid: grid)
        // Bound the number of clipped draws as well as the packet size.
        guard rects.count + regions.count <= 144 else { return nil }
        var bytes = Data([
            4, UInt8(serial >> 8), UInt8(serial & 255), UInt8(base.x + 128), UInt8(base.y + 128),
            UInt8(rects.count), UInt8(regions.count),
        ])
        // Common single-cell offsets fit in one base-15 byte. Larger
        // rectangles and offsets use a width/height byte and signed pair.
        for rect in rects {
            bytes.append(UInt8(rect.pos))
            if rect.width == 1 && rect.height == 1 && abs(rect.shift.x) <= 7 && abs(rect.shift.y) <= 7 {
                bytes.append(UInt8(15 * (rect.shift.x + 7) + rect.shift.y + 7))
            } else {
                bytes.append(255)
                bytes.append(UInt8((rect.width - 1) * 16 + rect.height - 1))
                bytes.append(UInt8(rect.shift.x + 128))
                bytes.append(UInt8(rect.shift.y + 128))
            }
        }
        if !chosen.isEmpty {
            for r in regions {
                bytes.append(UInt8(r.position & 255))
                bytes.append(UInt8((r.position >> 8) * 64 + (r.w - 1) * 8 + r.h - 1))
                bytes.append(UInt8(r.origin))
            }
            // Preserve more coefficients per cell as the atlas grows.
            let q: Int
            switch chosen.count {
            case ...49: q = 66
            case ...81: q = 52
            case ...121: q = 42
            default: q = 32
            }
            guard
                let jpeg = shot.atlas(
                    positions: order, limit: FinderCanvas.limit - bytes.count, quality: q, regional: true)
            else { return nil }
            bytes.append(jpeg)
            for pos in chosen { canvas.paint(pos, from: shot, tile: 16) }
        }
        return (bytes, canvas)
    }
}
