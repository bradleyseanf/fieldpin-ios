import Accelerate
import Foundation

/// Owned by the serial camera queue. No pixels leave memory except when
/// the selected watch requests a frame for the current foreground session.
public struct ViewfinderSampler {
    private var prior: [Int] = []
    private var moved: TimeInterval = 0
    public init() {}

    /// The camera and the small conversion buffers are both NV12. Let vImage
    /// low-pass the full sensor image before shrinking it to the watch.
    public mutating func image(y: vImage_Buffer, uv: vImage_Buffer, video: Bool, hd: Bool,
                               time: TimeInterval, limit: Int = ViewfinderJPEG.maxBytes) -> Data? {
        guard let square = Planes.crop(y: y, uv: uv), let source = square.resized(192),
              time.isFinite, (512...ViewfinderJPEG.maxBytes).contains(limit) else { return nil }
        let grid = source.signature()
        if prior.isEmpty || time < moved || zip(prior, grid).reduce(0, { $0 + abs($1.0 - $1.1) }) > grid.count * 6 {
            moved = time
        }
        prior = grid
        let elapsed = time - moved
        let budget = min(limit, elapsed < 0.35 ? 760 : (elapsed < 0.9 ? 1010 : 1360))
        let widths: [Int]
        if budget <= 800 { widths = [112, 96, 80, 64] }
        else if budget <= 1100 { widths = [144, 112, 96, 80, 64] }
        else { widths = [192, 160, 128, 112, 96, 80, 64] }
        var candidate: Data?
        for size in widths {
            guard var planes = size == 192 ? source : source.resized(size) else { continue }
            planes.normalize(video: video, hd: hd)
            guard let data = ViewfinderJPEG.pack(side: size, y: planes.y, uv: planes.uv, budget: budget) else {
                continue
            }
            // A very coarse quantizer is less useful than slightly fewer
            // pixels, especially while the phone is moving.
            if data[1] >= 22 || size <= 80 { return data }
            candidate = data
        }
        return candidate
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

        func resized(_ side: Int) -> Planes? {
            y.withUnsafeBytes { a in
                uv.withUnsafeBytes { b -> Planes? in
                    let n = UInt(self.side)
                    let light = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: a.baseAddress),
                                              height: n, width: n, rowBytes: self.side)
                    let color = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: b.baseAddress),
                                              height: n / 2, width: n / 2, rowBytes: self.side)
                    return Crop(y: light, uv: color).resized(side)
                }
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
