import Foundation

/// Packed from the top left. Four pixels per byte, highest two bits first.
/// Letterbox the source instead of cropping away the edges of the viewfinder.
public enum Preview {
    public static let width = 60
    public static let height = 80

    public static func pack(width sourceWidth: Int, height sourceHeight: Int,
                            sample: (Int, Int) -> UInt8) -> Data? {
        guard (1...16384).contains(sourceWidth), (1...16384).contains(sourceHeight) else { return nil }
        let targetW = min(width, max(1, sourceWidth * height / sourceHeight))
        let targetH = min(height, max(1, sourceHeight * width / sourceWidth))
        let left = (width - targetW) / 2
        let top = (height - targetH) / 2
        var bytes = [UInt8](repeating: 0, count: width * height / 4)
        for y in 0..<targetH {
            let sy = (2 * y + 1) * sourceHeight / (2 * targetH)
            for x in 0..<targetW {
                let sx = (2 * x + 1) * sourceWidth / (2 * targetW)
                let pixel = sample(sx, sy) >> 6
                let index = (y + top) * width + (x + left)
                bytes[index / 4] |= pixel << ((3 - index % 4) * 2)
            }
        }
        return Data(bytes)
    }
}
