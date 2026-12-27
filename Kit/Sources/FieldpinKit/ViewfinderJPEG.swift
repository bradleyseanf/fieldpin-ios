import Foundation

/// One self-contained 4:2:0 baseline scan for a circular watch. Both ends
/// know the JPEG tables. There is no metadata, file path or previous frame.
public enum ViewfinderJPEG {
    public static let maxBytes = 1_392
    static let maxDetailBytes = 2_304
    static let finderLimit = 2_720
    static let finderSides = sides + [208, 224, 240]
    public static let sides = [64, 80, 96, 112, 128, 144, 160, 176, 192]

    /// Inputs are centered, upright, full-range Y and interleaved CbCr.
    /// The budget includes both bytes that identify the side and quality.
    public static func pack(side: Int, y: [UInt8], uv: [UInt8], budget: Int, circular: Bool = true) -> Data? {
        guard sides.contains(side), y.count == side * side, uv.count == side * side / 2,
              (128...maxBytes).contains(budget) else { return nil }
        var blocks = [Int]()
        blocks.reserveCapacity(side * side * 3 / 2)
        for row in stride(from: 0, to: side, by: 16) {
            for column in stride(from: 0, to: side, by: 16) {
                let dx = column + 8 - side / 2, dy = row + 8 - side / 2
                // Skip detail only in whole blocks beyond the circular bezel.
                let visible = !circular || dx * dx + dy * dy <= (side / 2 + 12) * (side / 2 + 12)
                let top = row * side + column
                for i in 0..<4 {
                    transform(y, start: top + i / 2 * 8 * side + i % 2 * 8,
                              stride: side, step: 1, visible: visible, into: &blocks)
                }
                for i in 0..<2 {
                    transform(uv, start: row / 2 * side + column + i,
                              stride: side, step: 2, visible: visible, into: &blocks)
                }
            }
        }
        // Re-quantize the same coefficients. Never truncate a scan to fit.
        var low = 13, high = 78
        var best: Data?
        for _ in 0..<5 where low <= high {
            let q = (low + high) / 2
            if let bytes = encode(blocks, side: side, quality: q, limit: budget) {
                best = bytes
                low = q + 1
                if bytes.count * 10 >= budget * 9 { break }
            } else { high = q - 1 }
        }
        if best != nil || side != 64 { return best }
        // A dark, noisy sensor can exceed the transfer budget at every
        // quantizer. Keep color and low spatial frequencies before fine
        // detail, without changing protocol or depending on a prior frame.
        for detail in [32, 16, 8, 4, 2, 1] {
            if let bytes = encode(blocks, side: side, quality: 13, limit: budget, detail: detail) {
                return bytes
            }
        }
        return nil
    }

    // A separable 8 by 8 DCT. Each SIMD vector holds eight frequencies.
    private static let kernel: [SIMD8<Float>] = (0..<8).map { position in
        var row = SIMD8<Float>(repeating: 0)
        for u in 0..<8 {
            let angle = Double((2 * position + 1) * u) * .pi / 16
            row[u] = Float(cos(angle) * (u == 0 ? sqrt(0.125) : 0.5))
        }
        return row
    }

    private static func transform(_ plane: [UInt8], start: Int, stride: Int, step: Int,
                                  visible: Bool, into blocks: inout [Int]) {
        if !visible {
            blocks.append(contentsOf: repeatElement(0, count: 64))
            return
        }
        var rows = [SIMD8<Float>](repeating: .zero, count: 8)
        for y in 0..<8 {
            let base = start + stride * y
            var vector = SIMD8<Float>.zero
            for x in 0..<8 {
                vector += kernel[x] * (Float(plane[base + x * step]) - 128)
            }
            rows[y] = vector
        }
        var cols = [SIMD8<Float>](repeating: .zero, count: 8)
        for x in 0..<8 {
            var vector = SIMD8<Float>.zero
            for y in 0..<8 { vector += kernel[y] * rows[y][x] }
            cols[x] = vector
        }
        for i in JPEGTables.zigzag { blocks.append(Int(cols[i % 8][i / 8].rounded())) }
    }

    private struct Word {
        var code = 0
        var length = 0
    }

    private static func codes(_ table: [Int]) -> [Word] {
        var result = [Word](repeating: Word(), count: 256)
        var base = 0, next = 16
        for length in 1...16 {
            for _ in 0..<table[length - 1] {
                result[table[next]] = Word(code: base, length: length)
                next += 1
                base += 1
            }
            base *= 2
        }
        return result
    }

    private static let lightDC = codes(JPEGTables.lightDC)
    private static let lightAC = codes(JPEGTables.lightAC)
    private static let colorDC = codes(JPEGTables.colorDC)
    private static let colorAC = codes(JPEGTables.colorAC)

    private struct Scan {
        var bytes: [UInt8]
        var pending = 0
        var used = 0

        mutating func write(_ value: Int, _ width: Int) {
            pending = (pending << width) | value
            used += width
            while used >= 8 {
                used -= 8
                let byte = UInt8(truncatingIfNeeded: pending >> used)
                bytes.append(byte)
                if byte == 255 { bytes.append(0) }
            }
            pending &= (1 << used) - 1
        }

        mutating func put(_ table: [Word], run: Int, value: Int) {
            let width = Int.bitWidth - abs(value).leadingZeroBitCount
            let symbol = table[run * 16 + width]
            write(symbol.code, symbol.length)
            if width > 0 { write(value >= 0 ? value : value + (1 << width) - 1, width) }
        }
    }

    static func quantizers(_ table: [Int], quality: Int) -> [Int] {
        let scale = quality < 50 ? 5000 / quality : 200 - 2 * quality
        return table.map { max(1, min(255, ($0 * scale + 50) / 100)) }
    }

    private static func encode(_ blocks: [Int], side: Int, quality: Int, limit: Int,
                               detail: Int = 64) -> Data? {
        let light = quantizers(JPEGTables.luma, quality: quality)
        let color = quantizers(JPEGTables.chroma, quality: quality)
        var scan = Scan(bytes: [UInt8(side), UInt8(quality)])
        scan.bytes.reserveCapacity(limit + 128)
        var prior = [0, 0, 0]
        for base in stride(from: 0, to: blocks.count, by: 64) {
            let component = max(0, (base / 64) % 6 - 3)
            let q = component == 0 ? light : color
            let dc = component == 0 ? lightDC : colorDC
            let ac = component == 0 ? lightAC : colorAC
            var zeros = 0
            for i in 0..<detail {
                let raw = blocks[base + i]
                let value = (raw + (raw < 0 ? -q[i] / 2 : q[i] / 2)) / q[i]
                if i == 0 {
                    scan.put(dc, run: 0, value: value - prior[component])
                    prior[component] = value
                } else if value == 0 { zeros += 1 }
                else {
                    while zeros >= 16 { scan.put(ac, run: 15, value: 0); zeros -= 16 }
                    scan.put(ac, run: zeros, value: value)
                    zeros = 0
                }
            }
            if zeros > 0 || detail < 64 { scan.put(ac, run: 0, value: 0) }
            if scan.bytes.count > limit { return nil }
        }
        let padding = (8 - scan.used) % 8
        scan.write((1 << padding) - 1, padding)
        return scan.bytes.count <= limit ? Data(scan.bytes) : nil
    }
}

extension ViewfinderJPEG {
    // Optimize the set of retained AC coefficients for each block. This
    // leaves the watch's baseline JPEG tables and its decoder unchanged.
    private struct Term {
        let value: Int
        let index: Int
        let size: Int
        let benefit: Float
    }
    private struct CodingBlock {
        let dc: Int
        let light: Bool
        let start: Int
        let end: Int
        let dcBits: Int
        let weight: Float
    }
    private struct PathPoint {
        var score: Float = 0
        var prev = 0
        var at = 0
        var bits = 0
    }
    // A second trial only when the first pass had room for a finer
    // quantizer. The rise is continuous to avoid jumps on moving gradients.
    static func detailedScan(side: Int, y: [UInt8], uv: [UInt8], budget: Int) -> Data? {
        guard let first = packSharp(side: side, y: y, uv: uv, budget: budget) else { return nil }
        let space = max(0, 1370 - first.count * maxBytes / budget)
        guard space > 0 else { return first }
        let quality = min(68, 20 + Int(sqrt(2.3 * Double(space))))
        return packSharp(side: side, y: y, uv: uv, budget: budget, quality: quality) ?? first
    }

    /// Inputs are square full-range JPEG planes. Use the simpler packer
    /// for tile atlases. A very small budget can still require a smaller side.
    static func packSharp(side: Int, y: [UInt8], uv: [UInt8], budget: Int, quality: Int = 20, atlas: Bool = false,
                          weights: [Float]? = nil) -> Data? {
        guard finderSides.contains(side), weights == nil || weights?.count == side * side / 256,
            y.count == side * side, uv.count == side * side / 2,
            (128...finderLimit).contains(budget), (13...78).contains(quality)
        else { return nil }
        let radius = Double(side) / 2
        let light = quantizers(JPEGTables.luma, quality: quality)
        let chroma = quantizers(JPEGTables.chroma, quality: quality)
        var terms = [Term]()
        var blocks = [CodingBlock]()
        var scratch = [Int]()
        var previous = [0, 0, 0]
        // A mild Laplacian boost in the luma DCT. DC is unchanged and
        // higher frequencies get more contrast before bilinear enlargement.
        let focus = atlas || side > 192 || budget > maxDetailBytes
        let opening = !atlas && side == 192 && budget > maxDetailBytes
        let stabilizer: [Float] = JPEGTables.zigzag.map {
            guard focus else { return 1 }
            let u = $0 % 8, v = $0 / 8
            switch u * u + v * v {
            case 1: return atlas ? 5 : opening ? 8 : 14
            case 2: return atlas ? 2.5 : opening ? 3 : 4
            case 4, 5: return 1.6
            default: return 1
            }
        }
        let adj: [Double] = JPEGTables.zigzag.map {
            let u = Double($0 % 8) * Double.pi / 8
            let v = Double($0 / 8) * Double.pi / 8
            return 1.0 + (opening ? 0.095 : focus ? 0.065 : 0.24) * (2.0 - cos(u) - cos(v))
        }
        terms.reserveCapacity(side * side / 3)
        blocks.reserveCapacity(side * side / 256 * 6)
        for row in stride(from: 0, to: side, by: 16) {
            for col in stride(from: 0, to: side, by: 16) {
                let blockWeight = weights?[(row / 16) * (side / 16) + col / 16] ?? 1
                for i in 0..<6 {
                    let channel = max(0, i - 3)
                    let luma = channel == 0
                    let q = luma ? light : chroma
                    let b = luma ? 4 : 8
                    let x = col + (luma ? i % 2 * 8 : 0)
                    let r = row + (luma ? i / 2 * 8 : 0)
                    let u = Double(x + b) - radius
                    let v = Double(r + b) - radius
                    let dx = max(0, abs(u) - Double(b) - 1)
                    let dy = max(0, abs(v) - Double(b) - 1)
                    let visible = atlas || dx * dx + dy * dy <= radius * radius
                    let d = (u * u + v * v) / (radius * radius)
                    // Keep more detail near the center on full refreshes,
                    // especially when motion prevents native tile reuse.
                    let w: Double
                    if opening {
                        w = 1 + 8 * max(0, 1 - d * 2.5)
                    } else {
                        w = (luma ? 1.0 : (focus ? 1.35 : 0.8)) * (atlas ? 1 : 1 + (focus ? 0.75 : 2) * max(0, 1.0 - d * 1.3))
                    }
                    var dc = previous[channel]
                    let start = terms.count
                    if visible {
                        scratch.removeAll(keepingCapacity: true)
                        transform(
                            luma ? y : uv, start: luma ? r * side + x : r / 2 * side + x + i - 4, stride: side,
                            step: luma ? 1 : 2, visible: true, into: &scratch)
                        dc = (scratch[0] + (scratch[0] < 0 ? -q[0] / 2 : q[0] / 2)) / q[0]
                        for j in 1..<64 {
                            let raw = luma ? Int((Double(scratch[j]) * adj[j]).rounded()) : scratch[j]
                            if abs(raw) * 2 < q[j] { continue }
                            let k = (raw + (raw < 0 ? -q[j] / 2 : q[j] / 2)) / q[j]
                            let b = k * q[j]
                            let saved = b * (2 * raw - b)
                            if saved <= 0 { continue }
                            terms.append(
                                Term(
                                    value: k, index: j, size: Int.bitWidth - abs(k).leadingZeroBitCount,
                                    benefit: Float(saved) * stabilizer[j]))
                        }
                    }
                    let delta = dc - previous[channel]
                    let n = Int.bitWidth - abs(delta).leadingZeroBitCount
                    previous[channel] = dc
                    blocks.append(
                        CodingBlock(
                            dc: delta, light: luma, start: start, end: terms.count,
                            dcBits: (luma ? lightDC : colorDC)[n].length + n, weight: Float(w) * blockWeight))
                }
            }
        }
        var path = [PathPoint](repeating: PathPoint(), count: 64)
        var choices = [UInt64](repeating: 0, count: blocks.count)
        // For a chosen price per bit, find the best path through every
        // nonzero term, accounting for the run length since the previous
        // retained coefficient, zero runs and the final end-of-block code.
        func evaluate(_ lambda: Float) -> Int {
            var total = 0
            for (bi, block) in blocks.enumerated() {
                let ac = block.light ? lightAC : colorAC
                let eob = ac[0].length
                let zrl = ac[240].length
                let cost = lambda / block.weight
                var best = -cost * Float(eob)
                var end = 0
                var bits = eob
                var count = 1
                for j in block.start..<block.end {
                    let t = terms[j]
                    var maxScore: Float = -.infinity
                    var winner = 0
                    var length = 0
                    for k in 0..<count {
                        let run = t.index - path[k].at - 1
                        let size = ac[(run % 16) * 16 + t.size].length + zrl * (run / 16) + t.size
                        let score = path[k].score - cost * Float(size)
                        if score > maxScore {
                            maxScore = score
                            winner = k
                            length = path[k].bits + size
                        }
                    }
                    let score = maxScore + t.benefit
                    path[count] = PathPoint(score: score, prev: winner, at: t.index, bits: length)
                    let tail = t.index == 63 ? 0 : eob
                    if score - cost * Float(tail) > best {
                        best = score - cost * Float(tail)
                        end = count
                        bits = length + tail
                    }
                    count += 1
                }
                var selection: UInt64 = 0
                while end > 0 {
                    selection |= UInt64(1) << (end - 1)
                    end = path[end].prev
                }
                choices[bi] = selection
                total += block.dcBits + bits
            }
            return (total + 7) / 8 + 2
        }
        func write(_ decisions: [UInt64]) -> Data {
            var scan = Scan(bytes: [UInt8(side), UInt8(quality)])
            scan.bytes.reserveCapacity(budget + 96)
            for (bi, block) in blocks.enumerated() {
                let dc = block.light ? lightDC : colorDC
                let ac = block.light ? lightAC : colorAC
                scan.put(dc, run: 0, value: block.dc)
                var last = 0
                var mask = decisions[bi]
                while mask != 0 {
                    let idx = mask.trailingZeroBitCount
                    mask &= mask - 1
                    let item = terms[block.start + idx]
                    var zeros = item.index - last - 1
                    while zeros >= 16 {
                        scan.put(ac, run: 15, value: 0)
                        zeros -= 16
                    }
                    scan.put(ac, run: zeros, value: item.value)
                    last = item.index
                }
                if last < 63 { scan.put(ac, run: 0, value: 0) }
            }
            let padding = (8 - scan.used) % 8
            scan.write((1 << padding) - 1, padding)
            return Data(scan.bytes)
        }
        // Search the price on a logarithmic scale. Confirm actual encoded
        // size including stuffed 0xff bytes before returning a complete scan.
        var lo: Float = 0
        var hi: Float = 24.0
        var best: Data?
        var overhead = 8
        for _ in 0..<12 {
            let next = (lo + hi) / 2
            let expected = evaluate(exp2f(next) - 1)
            if expected <= budget - overhead || (expected <= budget && best == nil) {
                let bytes = write(choices)
                overhead = bytes.count - expected
                if bytes.count <= budget {
                    best = bytes
                    if bytes.count * 100 >= budget * 99 || next < 0.1 { break }
                    hi = next
                    continue
                }
            }
            lo = next
        }
        return best
    }
}
