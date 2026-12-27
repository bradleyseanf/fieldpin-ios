import Foundation

/// Each opaque 4 by 4 block uses two RGB565 endpoints and 16 two-bit selectors.
/// No reference frames, so a dropped message never leaves half an image behind.
public enum Preview {
    public typealias RGB = SIMD3<Int>

    public static func rgb(y: Int, cb: Int, cr: Int, videoRange: Bool, hd: Bool) -> RGB {
        let light = videoRange ? (y - 16) * 298 : y * 256
        let u = videoRange ? (cb - 128) * 255 / 224 : cb - 128
        let v = videoRange ? (cr - 128) * 255 / 224 : cr - 128
        func channel(_ value: Int) -> Int { max(0, min(255, (light + value + 128) >> 8)) }
        return RGB(channel((hd ? 403 : 359) * v),
                   channel((hd ? -48 : -88) * u - (hd ? 120 : 183) * v),
                   channel((hd ? 475 : 454) * u))
    }

    static func word(_ c: RGB) -> Int {
        ((c.x & 248) << 8) | ((c.y & 252) << 3) | (c.z >> 3)
    }

    static func expand(_ word: Int) -> RGB {
        RGB((word >> 11) * 255 / 31, ((word >> 5) & 63) * 255 / 63, (word & 31) * 255 / 31)
    }

    private static func dot(_ v: RGB, _ w: RGB) -> Int {
        2 * v.x * w.x + 4 * v.y * w.y + v.z * w.z
    }

    /// The phone handles color fitting. The watch needs only two blends per block.
    static func encode(_ samples: [RGB], into output: inout Data) {
        func opposite(_ origin: RGB) -> RGB {
            var best = origin
            var distance = -1
            for sample in samples {
                let d = sample &- origin
                let value = dot(d, d)
                if value > distance { distance = value; best = sample }
            }
            return best
        }
        let first = word(opposite(samples[0]))
        let last = word(opposite(expand(first)))
        let a = expand(first)
        let axis = expand(last) &- a
        let norm = max(1, dot(axis, axis))
        for endpoint in [first, last] {
            output.append(UInt8(endpoint >> 8))
            output.append(UInt8(endpoint & 255))
        }
        for row in 0..<4 {
            var mask: UInt8 = 0
            for column in 0..<4 {
                let delta = samples[4 * row + column] &- a
                let level = (3 * dot(delta, axis) + norm / 2) / norm
                mask = (mask << 2) | UInt8(clamping: min(3, max(0, level)))
            }
            output.append(mask)
        }
    }

    /// Use the same upright, mirrored pixels as the video connection. The round
    /// screen gets a centered square with no extra zoom applied on the watch.
    public static func pack(width: Int, height: Int, side: Int,
                            sample: (Int, Int) -> RGB) -> Data? {
        guard [24, 32, 48].contains(side), (1...16384).contains(width), (1...16384).contains(height) else { return nil }
        let length = min(width, height)
        let left = (width - length) / 2
        let top = (height - length) / 2
        let coords = (0..<(2 * side)).map { (2 * $0 + 1) * length / (4 * side) }
        var result = Data(capacity: side * side / 2)
        var block = [RGB](repeating: .zero, count: 16)
        for by in stride(from: 0, to: side, by: 4) {
            for bx in stride(from: 0, to: side, by: 4) {
                for i in 0..<16 {
                    let x = (bx + i % 4) * 2
                    let y = (by + i / 4) * 2
                    let x0 = left + coords[x], x1 = left + coords[x + 1]
                    let y0 = top + coords[y], y1 = top + coords[y + 1]
                    let pair1 = sample(x0, y0) &+ sample(x1, y0)
                    let pair2 = sample(x0, y1) &+ sample(x1, y1)
                    let c = (pair1 &+ pair2) / 4
                    block[i] = RGB(Int(UInt8(clamping: c.x)), Int(UInt8(clamping: c.y)), Int(UInt8(clamping: c.z)))
                }
                encode(block, into: &result)
            }
        }
        return result
    }
}
