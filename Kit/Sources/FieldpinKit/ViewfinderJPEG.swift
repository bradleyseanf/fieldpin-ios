import Foundation

/// One self-contained 4:2:0 baseline scan for a circular watch. Both ends
/// know the JPEG tables. There is no metadata, file path or previous frame.
public enum ViewfinderJPEG {
    public static let maxBytes = 1_392
    public static let sides = [64, 80, 96, 112, 128, 144, 160, 176, 192]

    /// Inputs are centered, upright, full-range Y and interleaved CbCr.
    /// The budget includes both bytes that identify the side and quality.
    public static func pack(side: Int, y: [UInt8], uv: [UInt8], budget: Int) -> Data? {
        guard sides.contains(side), y.count == side * side, uv.count == side * side / 2,
              (128...maxBytes).contains(budget) else { return nil }
        var blocks = [Int]()
        blocks.reserveCapacity(side * side * 3 / 2)
        for row in stride(from: 0, to: side, by: 16) {
            for column in stride(from: 0, to: side, by: 16) {
                let dx = column + 8 - side / 2, dy = row + 8 - side / 2
                // Skip detail only in whole blocks beyond the circular bezel.
                let visible = dx * dx + dy * dy <= (side / 2 + 12) * (side / 2 + 12)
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
