import Foundation

/// Conservative integer translation estimator for square, tightly packed Y8 frames.
public enum FinderMotion {
    /// Positive x moves a previous pixel right. Positive y moves it down.
    /// Search covers ±25% of the side on each axis. A nil result means that
    /// reusing detail from the previous frame is unsafe, even at zero offset.
    public static func offset(from previous: [UInt8], to current: [UInt8], side: Int) -> (x: Int, y: Int)? {
        var key = Reference(previous, side: side)
        return key.offset(to: current)
    }

    // A canvas can match several intermediate samples and several transfers
    // against the same immutable key. Cache only work independent of the new
    // camera frame, including the full integer self-similarity check.
    struct Reference: Sendable {
        private let frame: Frame
        private var thumbnail: [Int]?
        private var periodic: Bool?

        init(_ pixels: [UInt8], side: Int) {
            frame = Frame(bytes: pixels, side: side)
        }

        mutating func offset(to current: [UInt8]) -> (x: Int, y: Int)? {
            let side = frame.side
            guard side == 400 || side == 464, periodic != true,
                  frame.bytes.count == side * side, current.count == frame.bytes.count else { return nil }
            let small = thumbnail ?? frame.thumbnail()
            thumbnail = small
            let next = Frame(bytes: current, side: side)
            guard let coarse = coarseOffset(small, next),
                  let offset = refine(frame, next, coarse) else { return nil }
            if periodic == nil { periodic = isPeriodic(frame) }
            return periodic == true ? nil : offset
        }
    }

    private typealias Shift = (x: Int, y: Int)

    private struct Frame: Sendable {
        let bytes: [UInt8]
        let side: Int

        // Work in sums of four pixels to reduce noise and avoid rounding.
        @inline(__always) func sum(_ i: Int) -> Int {
            Int(bytes[i]) + Int(bytes[i + 1]) + Int(bytes[i + side]) + Int(bytes[i + side + 1])
        }

        @inline(__always) func gradient(_ i: Int) -> Shift {
            (sum(i + 2) - sum(i - 2), sum(i + 2 * side) - sum(i - 2 * side))
        }

        // Average 8×8 windows on a four-pixel stride. Build adjacent 4×4
        // sums first. The last row and column are only scratch storage.
        func thumbnail() -> [Int] {
            let w = side / 4
            var plane = [Int](repeating: 0, count: w * w)
            for y in 0..<w {
                for x in 0..<w {
                    let i = 4 * (y * side + x)
                    let j = i + 2 * side
                    plane[y * w + x] = sum(i) + sum(i + 2) + sum(j) + sum(j + 2)
                }
            }
            for y in 0..<(w - 1) {
                for x in 0..<(w - 1) {
                    let i = y * w + x
                    plane[i] = (plane[i] + plane[i + 1] + plane[i + w] + plane[i + w + 1] + 32) / 64
                }
            }
            return plane
        }
    }

    // Compare every candidate on a 12×12 grid in the common area. Variance
    // of clipped differences tolerates exposure changes and small occlusions.
    private static func coarseOffset(_ p: [Int], _ b: Frame) -> Shift? {
        let q = b.thumbnail()
        let w = b.side / 4, limit = w / 4, count = 2 * limit + 1
        var costs = [Int](repeating: 0, count: count * count)
        var best = Int.max
        var winner: Shift = (0, 0)
        for dy in -limit...limit {
            let y0 = max(0, -dy), height = w - abs(dy) - 1
            for dx in -limit...limit {
                let x0 = max(0, -dx), width = w - abs(dx) - 1
                let shift = dy * w + dx
                var total = 0, squared = 0
                for y in 0..<12 {
                    let row = (y0 + (2 * y + 1) * height / 24) * w + x0
                    for x in 0..<12 {
                        let i = row + (2 * x + 1) * width / 24
                        let d = min(36, max(-36, q[i + shift] - p[i]))
                        total += d
                        squared += d * d
                    }
                }
                let cost = 144 * squared - total * total
                costs[(dy + limit) * count + dx + limit] = cost
                if cost < best {
                    best = cost
                    winner = (dx, dy)
                }
            }
        }

        // Demand a distinct minimum outside the winner's local neighborhood.
        // Add a small noise floor (two squared luma levels) before comparing.
        var next = Int.max
        for y in -limit...limit {
            for x in -limit...limit where max(abs(y - winner.y), abs(x - winner.x)) > 2 {
                next = min(next, costs[(y + limit) * count + x + limit])
            }
        }
        let floor = 2 * 144 * 144
        guard 100 * (best + floor) < 85 * (next + floor) else { return nil }
        return (winner.x * 4, winner.y * 4)
    }

    // Keep a margin for ±4 pixel refinement, gradient neighbors, and 2×2 sums.
    private struct Overlap {
        let x: Int, y: Int, width: Int, height: Int
        init(_ side: Int, _ shift: Shift) {
            x = max(0, -shift.x) + 7
            y = max(0, -shift.y) + 7
            width = side - abs(shift.x) - 16
            height = side - abs(shift.y) - 16
        }
    }

    private static func refine(_ a: Frame, _ b: Frame, _ coarse: Shift) -> Shift? {
        let area = Overlap(a.side, coarse)
        let center = coarse.y * a.side + coarse.x
        let count = 36 * 64
        var indices = [Int](repeating: 0, count: count)
        var reference = indices
        var histogram = [Int](repeating: 0, count: 2041)

        // Use a 48×48 grid grouped into 6×6 tiles. Estimate the exposure
        // difference by the median so a moving foreground has little effect.
        for tile in 0..<36 {
            for k in 0..<64 {
                let row = tile / 6 * 8 + k / 8
                let col = tile % 6 * 8 + k % 8
                let y = area.y + (2 * row + 1) * area.height / 96
                let x = area.x + (2 * col + 1) * area.width / 96
                let index = y * a.side + x
                let value = a.sum(index)
                indices[64 * tile + k] = index
                reference[64 * tile + k] = value
                histogram[1020 + b.sum(index + center) - value] += 1
            }
        }
        var cumulative = 0, bias = 0
        for i in histogram.indices {
            cumulative += histogram[i]
            if cumulative >= count / 2 {
                bias = i - 1020
                break
            }
        }
        guard abs(bias) < 4 * 35 else { return nil }

        // Minimize robust absolute error globally. Keep each tile's residual
        // variance to check whether the local motions agree with that shift.
        var local = [Int](repeating: 0, count: 36 * 81)
        var minimum = Int.max, best = 0
        for candidate in 0..<81 {
            let shift = center + (candidate / 9 - 4) * a.side + candidate % 9 - 4
            var cost = 0
            for tile in 0..<36 {
                var total = 0, squared = 0
                for k in (tile * 64)..<(tile * 64 + 64) {
                    let d = b.sum(indices[k] + shift) - reference[k] - bias
                    cost += min(4 * 40, abs(d))
                    total += d
                    squared += d * d
                }
                local[tile * 81 + candidate] = 64 * squared - total * total
            }
            if cost < minimum {
                minimum = cost
                best = candidate
            }
        }

        // Search past the allowed limit but never clamp an out-of-range
        // winner to the edge of the accepted region.
        let result: Shift = (coarse.x + best % 9 - 4, coarse.y + best / 9 - 4)
        let shift = result.y * a.side + result.x
        guard abs(result.x) <= a.side / 4, abs(result.y) <= a.side / 4,
              minimum <= 4 * count * 13,
              perimeterMatches(a, b, area, shift, bias),
              tilesAgree(a, b, shift, bias, indices, local, best) else { return nil }
        return result
    }

    // A large centered moving subject can dominate the global minimum. Seek
    // independent evidence near the boundary of the common area.
    private static func perimeterMatches(
        _ a: Frame, _ b: Frame, _ area: Overlap, _ shift: Int, _ bias: Int
    ) -> Bool {
        var textured = 0, agreeing = 0
        for edge in 0..<4 {
            for i in 0..<64 {
                let x = edge < 2 ? edge * area.width : (2 * i + 1) * area.width / 128
                let y = edge < 2 ? (2 * i + 1) * area.height / 128 : (edge - 2) * area.height
                let index = (area.y + y) * a.side + area.x + x
                let p = a.gradient(index), q = b.gradient(index + shift)
                let pp = p.x * p.x + p.y * p.y
                let qq = q.x * q.x + q.y * q.y
                guard max(pp, qq) > 64 * 64 else { continue }
                textured += 1
                let d = b.sum(index + shift) - a.sum(index) - bias
                let dot = p.x * q.x + p.y * q.y
                if abs(d) < 4 * 24, Double(dot) > 0.5 * sqrt(Double(pp) * Double(qq)) {
                    agreeing += 1
                }
            }
        }
        return agreeing >= 8 && 10 * agreeing >= 6 * textured
    }

    private static func tilesAgree(
        _ a: Frame, _ b: Frame, _ shift: Int, _ bias: Int,
        _ indices: [Int], _ local: [Int], _ best: Int
    ) -> Bool {
        var xx = 0, yy = 0, xy = 0, energy = 0, cross = 0
        var useful = 0, consistent = 0, strong = 0, outer = 0
        var rows = 0, columns = 0
        for tile in 0..<36 {
            var pp = 0, qq = 0, pq = 0, error = 0
            for k in (tile * 64)..<(tile * 64 + 64) {
                let index = indices[k]
                let p = a.gradient(index), q = b.gradient(index + shift)
                pp += p.x * p.x + p.y * p.y
                qq += q.x * q.x + q.y * q.y
                pq += p.x * q.x + p.y * q.y
                xx += p.x * p.x
                yy += p.y * p.y
                xy += p.x * p.y
                error += min(4 * 40, abs(b.sum(index + shift) - a.sum(index) - bias))
            }
            energy += qq
            cross += pq
            guard max(pp, qq) > 64 * 16 * 100 else { continue }
            useful += 1
            guard Double(pq) > 0.63 * sqrt(Double(pp) * Double(qq)), error < 64 * 4 * 15 else { continue }

            // Reject rotation, zoom and parallax when local optima disagree.
            let base = tile * 81
            var winner = best
            for i in 0..<81 where local[base + i] < local[base + winner] { winner = i }
            guard abs(winner % 9 - best % 9) <= 1, abs(winner / 9 - best / 9) <= 1 else { continue }
            consistent += 1
            let row = tile / 6, column = tile % 6
            rows |= 1 << row
            columns |= 1 << column
            if row == 0 || row == 5 || column == 0 || column == 5 { outer += 1 }
            // Allow a neighboring pixel to win on a fractional pan if the
            // variance difference is within 20% plus three squared luma levels.
            let tolerance = 3 * 64 * 64 * 16
            if 5 * local[base + best] <= 6 * local[base + winner] + 5 * tolerance { strong += 1 }
        }

        // Require broad spatial support and texture along both axes.
        // A single straight edge cannot constrain translation along its length.
        let trace = Double(xx + yy)
        let determinant = Double(xx) * Double(yy) - Double(xy) * Double(xy)
        return consistent >= 10 && 10 * consistent >= 6 * useful && 2 * strong >= useful
            && outer >= 6 && rows.nonzeroBitCount >= 5 && columns.nonzeroBitCount >= 5
            && determinant > 0.055 * trace * trace && Double(cross) > 0.48 * sqrt(trace * Double(energy))
    }

    // A repeated pattern can alias to a single good coarse candidate when
    // its period is not divisible by four. Check self-similarity at integer
    // offsets in a half-plane. Most candidates fail after a few probes.
    private static func isPeriodic(_ a: Frame) -> Bool {
        let n = a.side, limit = n / 4
        for sign in [-1, 1] {
            var anchors = [Int](repeating: 0, count: 64)
            var reference = anchors
            for i in 0..<64 {
                // Scatter probes off the regular grid to avoid sampling the
                // same phase of a stripe or tile on every iteration.
                let x = (i * 59 + 43) % 127 * (n - limit - 2) / 127
                let y = (i * 97 + 19) % 151 * (n - limit - 2) / 151 + (sign < 0 ? limit : 0)
                anchors[i] = y * n + x
                reference[i] = a.sum(anchors[i])
            }
            for dy in 0...limit {
                for dx in (dy < 8 ? 8 : 0)...limit {
                    let shift = dy * sign * n + dx
                    var misses = 0
                    for i in 0..<64 {
                        if abs(a.sum(anchors[i] + shift) - reference[i]) > 4 * 12 { misses += 1 }
                        if misses > 2 { break }
                    }
                    guard misses <= 2 else { continue }

                    // Verify against the entire overlap before rejecting it.
                    var mismatches = 0
                    for y in 0..<16 {
                        let row = max(0, -dy * sign) + (2 * y + 1) * (n - dy - 2) / 32
                        for x in 0..<16 {
                            let i = row * n + (2 * x + 1) * (n - dx - 2) / 32
                            if abs(a.sum(i + shift) - a.sum(i)) > 4 * 12 { mismatches += 1 }
                        }
                    }
                    if mismatches < 9 { return true }
                }
            }
        }
        return false
    }
}
