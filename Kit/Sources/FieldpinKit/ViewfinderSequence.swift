import Foundation

/// One short-lived 4:2:0 camera sample. These planes never cross the radio.
/// Keeping the exact source of a full frame lets the next updates be
/// independent of one another, even when a Bluetooth message is missed.
public struct ViewfinderSample: Sendable {
    public let scan: Data
    let y: [UInt8]
    let uv: [UInt8]

    fileprivate var side: Int { Int(scan.first ?? 0) }

    /// If two adjacent exposures are almost identical, send one sharper
    /// update instead of showing a duplicate. Count high-contrast movement
    /// in a small area as well as an overall change in the scene.
    public func moved(from prior: Self) -> Bool {
        guard side == prior.side, y.count == prior.y.count,
              !y.isEmpty, uv.count.isMultiple(of: 2), uv.count == prior.uv.count else { return false }
        var large = 0, total = 0
        for i in stride(from: 0, to: y.count, by: 4) {
            let delta = abs(Int(y[i]) - Int(prior.y[i]))
            total += delta
            if delta >= 25 { large += 1 }
        }
        if large > y.count / 800 || total > y.count { return true }
        var color = 0
        for i in stride(from: 0, to: uv.count, by: 8) {
            color += abs(Int(uv[i]) - Int(prior.uv[i]))
            color += abs(Int(uv[i+1]) - Int(prior.uv[i+1]))
        }
        return color > uv.count
    }

    /// Allocate a larger single scan only after both endpoints negotiate it.
    public func detailed() -> Self {
        guard side >= 144, scan.count >= 2, let data = ViewfinderJPEG.packSharp(
            side: side, y: y, uv: uv, budget: ViewfinderJPEG.maxDetailBytes, quality: max(37, Int(scan[1]))
        ) else { return self }
        return Self(scan: data, y: y, uv: uv)
    }

    /// Compare intensity and color in each 16 px JPEG unit. Ignore sensor
    /// noise, but keep small moving edges and equally bright color changes.
    private func changed(_ reference: Self, _ x: Int, _ row: Int, stride: Int) -> Bool {
        var light = 0, strong = 0
        for line in row..<row + 16 {
            let start = line * stride + x
            for i in start..<start + 16 {
                let d = abs(Int(y[i]) - Int(reference.y[i]))
                light += d
                if d >= 23 { strong += 1 }
            }
            if light > 1_152 || strong >= 6 { return true }
        }
        var color = 0
        for line in (row / 2)..<(row / 2 + 8) {
            let start = line * stride + x
            for i in start..<start + 16 {
                let d = abs(Int(uv[i]) - Int(reference.uv[i]))
                if d > 32 { return true }
                color += d
            }
        }
        return color > 440
    }

    // A patch is a square JPEG atlas with no circular crop. Byte 1 is
    // reserved outside the valid range of full-frame dimensions. Then the
    // base index, output width, count and sorted tile destinations follow.
    func patch(on reference: Self, key: Int) -> Data? {
        let width = side
        guard (0..<6).contains(key), width == reference.side, width >= 96,
              ViewfinderJPEG.sides.contains(width), y.count == width * width, uv.count == y.count / 2,
              y.count == reference.y.count, uv.count == reference.uv.count else { return nil }
        let grid = width / 16
        var indices = [UInt8]()
        let maxCount = min(36, grid * grid / 2)
        for i in 0..<grid * grid {
            let x = i % grid * 16, row = i / grid * 16
            let dx = x + 8 - width / 2, dy = row + 8 - width / 2
            let radius = width / 2 + 12
            if dx * dx + dy * dy > radius * radius { continue }
            if changed(reference, x, row, stride: width) {
                indices.append(UInt8(i))
                if indices.count > maxCount { return nil }
            }
        }
        guard !indices.isEmpty else { return nil }
        let columns = indices.count <= 16 ? 4 : indices.count <= 25 ? 5 : 6
        let side = columns * 16
        let limit = min(scan.count * 3 / 4, 810) - 4 - indices.count
        guard limit >= 128 else { return nil }
        var light = [UInt8](repeating: 128, count: side * side)
        var color = [UInt8](repeating: 128, count: side * side / 2)
        for (tile, position) in indices.enumerated() {
            let srcX = Int(position) % grid * 16, srcY = Int(position) / grid * 16
            let dstX = tile % columns * 16, dstY = tile / columns * 16
            for row in 0..<16 {
                let a = (srcY + row) * width + srcX, b = (dstY + row) * side + dstX
                light[b..<b + 16] = y[a..<a + 16]
                if row < 8 {
                    let u = (srcY / 2 + row) * width + srcX, v = (dstY / 2 + row) * side + dstX
                    color[v..<v + 16] = uv[u..<u + 16]
                }
            }
        }
        guard let packed = ViewfinderJPEG.pack(side: side, y: light, uv: color, budget: limit, circular: false),
              Int(packed[1]) >= max(21, Int(scan[1]) - 6) else { return nil }
        var result = Data([1, UInt8(key), UInt8(width), UInt8(indices.count)])
        result.append(contentsOf: indices)
        result.append(packed)
        return result
    }
}

/// A burst starts with a confirmed full frame, never an update. Region
/// packets always describe *all* changes from that full frame. A pan,
/// size change or poor compression simply starts a new reference.
public struct ViewfinderSequence: Sendable {
    private var reference: ViewfinderSample
    public private(set) var key = 0

    public init(first: ViewfinderSample) { reference = first }

    public mutating func encode(_ sample: ViewfinderSample, index: Int) -> Data {
        if (1...6).contains(index), index > key, let patch = sample.patch(on: reference, key: key) {
            return patch
        }
        reference = sample
        key = index
        return sample.scan
    }
}
