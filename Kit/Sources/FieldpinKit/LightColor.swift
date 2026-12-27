import Foundation

/// Hue is an angle. Saturation is a percent. Brightness stays independent.
public struct LightColor: Equatable, Sendable {
    public let hue: Int
    public let saturation: Int

    public init?(hue: Int, saturation: Int) {
        guard (0...359).contains(hue), (0...100).contains(saturation) else { return nil }
        self.hue = hue
        self.saturation = saturation
    }

    init?(attributes: [Double]?) {
        guard let values = attributes, values.count == 2, (0...360).contains(values[0]),
              (0...100).contains(values[1]) else { return nil }
        self.init(hue: Int(values[0].rounded()) % 360, saturation: Int(values[1].rounded()))
    }

    public init?(packed: Int) {
        guard packed >= 0 && packed < 360 * 101 else { return nil }
        self.init(hue: packed / 101, saturation: packed % 101)
    }

    public var packed: Int { hue * 101 + saturation }

    /// Relative to the wheel center. Red is on the right and green above.
    public init?(wheelX x: Double, wheelY y: Double) {
        guard x.isFinite, y.isFinite else { return nil }
        let angle = Int((-atan2(y, x) * 180 / .pi).rounded())
        let radius = min(1, hypot(x, y))
        self.init(hue: (angle + 360) % 360, saturation: Int((radius * 100).rounded()))
    }

    public var wheelPoint: (x: Double, y: Double) {
        let angle = Double(hue) * .pi / 180
        let radius = Double(saturation) / 100
        return (radius * cos(angle), -radius * sin(angle))
    }

    // Some bridges convert a requested color to XY or RGB before reporting.
    func matches(_ other: LightColor) -> Bool {
        guard abs(saturation - other.saturation) <= 12 else { return false }
        let delta = abs(hue - other.hue)
        return min(saturation, other.saturation) < 8 || min(delta, 360 - delta) <= 14
    }
}

public enum HomeChange: Equatable, Sendable {
    case power(Bool)
    case brightness(Int)
    case color(LightColor)
    case light(color: LightColor, brightness: Int)

    public func allowed(on state: HomeState) -> Bool {
        guard state.available, state.favorite.kind.canControl else { return false }
        switch self {
        case .power: return true
        case let .brightness(percent): return state.canDim && (1...100).contains(percent)
        case .color: return state.supportsColor
        case let .light(_, percent): return state.supportsColor && state.canDim && (1...100).contains(percent)
        }
    }

    public func confirmed(by state: HomeState) -> Bool {
        guard allowed(on: state) else { return false }
        switch self {
        case let .power(on): return state.isOn == on
        case let .brightness(percent):
            guard let actual = state.level else { return false }
            return state.isOn == true && abs(actual - percent) <= 2
        case let .color(requested):
            guard let actual = state.color else { return false }
            return state.isOn == true && requested.matches(actual)
        case let .light(color, percent):
            return Self.color(color).confirmed(by: state) && Self.brightness(percent).confirmed(by: state)
        }
    }
}
