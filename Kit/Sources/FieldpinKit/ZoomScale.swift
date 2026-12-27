import Foundation

/// Tenths of the displayed camera ratio. Apple's virtual lens multipliers
/// need not be 1, and individual front and rear cameras have different ranges.
public struct ZoomScale: Equatable, Sendable {
    public let low: Int
    public let high: Int
    public let current: Int
    private let minimum: CGFloat
    private let maximum: CGFloat
    private let multiplier: CGFloat

    public init(minimum: CGFloat, maximum: CGFloat, current: CGFloat, multiplier: CGFloat) {
        let base = minimum.isFinite && minimum > 0 ? min(minimum, 1000) : 1
        let top = maximum.isFinite ? max(base, min(maximum, 1000)) : base
        let factor = multiplier.isFinite && multiplier > 0 ? min(100, multiplier) : 1
        let actual = current.isFinite ? min(top, max(base, current)) : base
        low = min(100, max(1, Int((base * factor * 10).rounded(.up))))
        high = min(100, max(low, Int((top * factor * 10).rounded(.down))))
        self.current = min(high, max(low, Int((actual * factor * 10).rounded())))
        self.minimum = base
        self.maximum = top
        self.multiplier = factor
    }

    public func hardware(_ tenths: Int) -> CGFloat {
        let selected = max(low, min(high, tenths))
        return max(minimum, min(maximum, CGFloat(selected) / (multiplier * 10)))
    }
}
