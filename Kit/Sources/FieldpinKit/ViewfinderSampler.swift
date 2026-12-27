import Accelerate
import Foundation

/// Owned by the serial camera queue. No pixels leave memory except when
/// the selected watch requests a frame for the current foreground session.
public struct ViewfinderSampler {
    private var prior: [Int] = []
    private var previous: Planes?
    private var sampled: TimeInterval?
    private var profile = 0
    public init() {}

    public mutating func image(y: vImage_Buffer, uv: vImage_Buffer, video: Bool, hd: Bool,
                               time: TimeInterval, limit: Int = ViewfinderJPEG.maxBytes) -> Data? {
        sample(y: y, uv: uv, video: video, hd: hd, time: time, limit: limit)?.scan
    }

    /// Downsample before measuring motion. Filter only small fluctuations
    /// between nearby samples, never carry a scene across an interruption.
    public mutating func sample(y: vImage_Buffer, uv: vImage_Buffer, video: Bool, hd: Bool,
                                time: TimeInterval, limit: Int = ViewfinderJPEG.maxBytes) -> ViewfinderSample? {
        guard let square = Planes.crop(y: y, uv: uv),
              time.isFinite, (512...ViewfinderJPEG.maxBytes).contains(limit) else { return nil }
        // On the Venu 4 the round trip dominates the cost of each message.
        // Do not discard detail just because the photographer moves.
        let budget = limit
        let target = budget >= 1_180 ? 160 : (budget >= 900 ? 144 : budget >= 720 ? 112 : 96)
        guard var source = square.resized(target) else { return nil }
        let grid = source.signature()
        let format = (video ? 1 : 0) + (hd ? 2 : 0)
        let age = sampled.map { time - $0 } ?? 0
        if !prior.isEmpty, profile == format, age > 0, age < 0.22,
           let previous, previous.side == source.side {
            let difference = zip(prior, grid).reduce(0) { $0 + abs($1.0 - $1.1) }
            let drift = zip(prior, grid).reduce(0) { $0 + ($1.0 - $1.1) }
            if difference <= grid.count * 2 && abs(drift) < grid.count {
                source.quiet(using: previous)
            }
        }
        profile = format
        sampled = time
        previous = source
        prior = grid
        source.normalize(video: video, hd: hd)
        if let scan = ViewfinderJPEG.detailedScan(side: target, y: source.y, uv: source.uv, budget: budget) {
            return ViewfinderSample(scan: scan, y: source.y, uv: source.uv)
        }
        // Even a pathological, noisy input must yield a complete scan.
        for size in ViewfinderJPEG.sides.reversed() where size < target {
            guard var planes = square.resized(size) else { continue }
            planes.normalize(video: video, hd: hd)
            if let data = ViewfinderJPEG.pack(side: size, y: planes.y, uv: planes.uv, budget: budget) {
                return ViewfinderSample(scan: data, y: planes.y, uv: planes.uv)
            }
        }
        return nil
    }

    private struct Crop {
        var y: vImage_Buffer
        var uv: vImage_Buffer

        func resized(_ side: Int) -> Planes? {
            var light = y, color = uv
            var output = Planes(side: side)
            let result = output.y.withUnsafeMutableBytes { luma in
                output.uv.withUnsafeMutableBytes { chroma -> Bool in
                    var toY = vImage_Buffer(data: luma.baseAddress, height: UInt(side), width: UInt(side), rowBytes: side)
                    var toUV = vImage_Buffer(data: chroma.baseAddress, height: UInt(side / 2),
                                             width: UInt(side / 2), rowBytes: side)
                    let flags = vImage_Flags(kvImageNoFlags)
                    return vImageScale_Planar8(&light, &toY, nil, flags) == kvImageNoError &&
                        vImageScale_CbCr8(&color, &toUV, nil, flags) == kvImageNoError
                }
            }
            return result ? output : nil
        }
    }

    private struct Planes {
        let side: Int
        var y: [UInt8]
        var uv: [UInt8]
        init(side: Int) {
            self.side = side
            y = [UInt8](repeating: 0, count: side * side)
            uv = [UInt8](repeating: 0, count: side * side / 2)
        }

        static func crop(y: vImage_Buffer, uv: vImage_Buffer) -> Crop? {
            guard let a = y.data, let b = uv.data, y.width >= 64, y.height >= 64,
                  max(y.width, y.height) <= 16_384, y.rowBytes <= 262_144, uv.rowBytes <= 262_144,
                  y.rowBytes >= y.width, uv.width >= y.width / 2, uv.height >= y.height / 2,
                  uv.rowBytes >= y.width else { return nil }
            let size = min(y.width, y.height) & ~1
            let top = Int((y.height - size) / 2) & ~1
            let left = Int((y.width - size) / 2) & ~1
            return Crop(y: vImage_Buffer(data: a.advanced(by: y.rowBytes * top + left),
                                         height: size, width: size, rowBytes: y.rowBytes),
                        uv: vImage_Buffer(data: b.advanced(by: uv.rowBytes * (top / 2) + left),
                                          height: size / 2, width: size / 2, rowBytes: uv.rowBytes))
        }

        // A hard change remains exact. The small noise floor decays with
        // each sample so a stationary phone gets a steadier, cleaner key.
        mutating func quiet(using prior: Planes) {
            for i in y.indices {
                let a = Int(y[i]), b = Int(prior.y[i])
                let d = abs(a - b)
                if d <= 5 { y[i] = UInt8((a + 2*b + 1) / 3) }
                else if d <= 10 { y[i] = UInt8((2*a + b + 1) / 3) }
            }
            for i in uv.indices {
                let a = Int(uv[i]), b = Int(prior.uv[i])
                if abs(a - b) <= 7 { uv[i] = UInt8((a + 2*b + 1) / 3) }
            }
        }

        func signature() -> [Int] {
            var grid = [Int]()
            for row in stride(from: 0, to: side, by: 16) {
                for col in stride(from: 0, to: side, by: 16) {
                    var sum = 0
                    for dy in stride(from: 2, to: 16, by: 4) {
                        for dx in stride(from: 2, to: 16, by: 4) {
                            sum += Int(y[(row + dy) * side + col + dx])
                        }
                    }
                    grid.append(sum / 16)
                }
            }
            return grid
        }

        // The viewfinder uses full-range JPEG YCbCr. Convert BT.709 camera
        // colors directly to BT.601, including the chroma contribution to Y.
        mutating func normalize(video: Bool, hd: Bool) {
            if !video && !hd { return }
            for row in 0..<(side / 2) {
                for col in stride(from: 0, to: side, by: 2) {
                    let i = row * side + col
                    let u = (Int(uv[i]) - 128) * 255 / (video ? 224 : 255)
                    let v = (Int(uv[i + 1]) - 128) * 255 / (video ? 224 : 255)
                    uv[i] = UInt8(clamping: 128 + (hd ? (253 * u - 28 * v + 128) >> 8 : u))
                    uv[i + 1] = UInt8(clamping: 128 + (hd ? (252 * v - 19 * u + 128) >> 8 : v))
                    let delta = hd ? (26 * u + 50 * v + 128) >> 8 : 0
                    for dy in 0..<2 {
                        let start = (2 * row + dy) * side + col
                        for j in start...start + 1 {
                            let luma = Int(y[j])
                            let full = video ? ((luma - 16) * 298 + 128) >> 8 : luma
                            y[j] = UInt8(clamping: full + delta)
                        }
                    }
                }
            }
        }
    }
}
