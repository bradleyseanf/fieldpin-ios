import Foundation

/// A single boundary around the same coarse center stored on the watch.
/// The phone only evaluates individual fixes. It never needs a path.
public struct AreaRefresh: Sendable, Equatable {
    public let latitude: Double
    public let longitude: Double
    public let radius: Double
    private let scale: Double

    public init(_ area: NearbyArea) {
        latitude = Double(area.origin.latE6) / 1e6
        longitude = Double(area.origin.lonE6) / 1e6
        scale = area.origin.longitudeScale
        // Begin a little before the edge to leave room for a slow transfer.
        radius = 0.78 * Double(area.radius)
    }

    // Significant-change events can be coarser than a map fix. Treat them
    // only as a hint to request a fresh fix, never as a download coordinate.
    public func movementMayLeave(latitude lat: Double, longitude lon: Double,
                                  accuracy: Double, timestamp: Date, saved: Date,
                                  now: Date = Date()) -> Bool {
        guard (-84.9...84.9).contains(lat), (-180...180).contains(lon),
              (0...2_000).contains(accuracy), (-5...90).contains(now.timeIntervalSince(timestamp)),
              now.timeIntervalSince(saved) >= 120 else { return false }
        return distance(latitude: lat, longitude: lon) + accuracy >= radius
    }

    private func distance(latitude lat: Double, longitude lon: Double) -> Double {
        var delta = lon - longitude
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        return hypot(delta * scale, (lat - latitude) * Projection.meters)
    }

    public enum Trigger: Sendable { case visit, exit }
    public enum Decision: Sendable { case keep, refresh, retryOnVisit }

    public func decision(trigger: Trigger, enabled: Bool, selected: Bool, precise: Bool,
                         backgroundAllowed: Bool, latitude lat: Double, longitude lon: Double,
                         accuracy: Double, timestamp: Date, saved: Date, now: Date = Date()) -> Decision {
        guard enabled, selected, precise, trigger == .visit || backgroundAllowed else { return .keep }
        guard (-84.9...84.9).contains(lat), (-180...180).contains(lon),
              (0...min(250, radius * 0.4)).contains(accuracy),
              (-5...90).contains(now.timeIntervalSince(timestamp)) else { return .retryOnVisit }
        let age = now.timeIntervalSince(saved)
        if trigger == .visit && age >= 7 * 86_400 { return .refresh }
        guard distance(latitude: lat, longitude: lon) >= radius else { return .keep }
        // Repeated boundary exits in a fast vehicle must not turn into
        // continuous requests. A visit to Maps bypasses this cooldown.
        if trigger == .exit && age < 120 && age >= 0 { return .retryOnVisit }
        return .refresh
    }
}
