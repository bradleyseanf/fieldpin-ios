import XCTest
@testable import FieldpinKit

final class AreaRefreshTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func region(_ longitude: Int = 0, latitude: Int = 0, radius: Int = 2_000) -> AreaRefresh {
        AreaRefresh(NearbyArea(origin: Projection(latE6: latitude, lonE6: longitude),
                               radius: radius, lines: []))
    }

    private func decide(_ trigger: AreaRefresh.Trigger = .exit, region: AreaRefresh? = nil,
                        enabled: Bool = true, selected: Bool = true, precise: Bool = true,
                        background: Bool = true, lat: Double = 0, lon: Double = 0.02,
                        accuracy: Double = 15, fixAge: Double = 5, age: Double = 300) -> AreaRefresh.Decision {
        (region ?? self.region()).decision(trigger: trigger, enabled: enabled, selected: selected,
            precise: precise, backgroundAllowed: background, latitude: lat, longitude: lon, accuracy: accuracy,
            timestamp: now.addingTimeInterval(-fixAge), saved: now.addingTimeInterval(-age), now: now)
    }

    func testOptInAndWatchBindingPrecedeEveryLocationDecision() {
        for trigger: AreaRefresh.Trigger in [.exit, .visit] {
            XCTAssertEqual(decide(trigger, enabled: false, age: 800_000), .keep)
            XCTAssertEqual(decide(trigger, selected: false, age: 800_000), .keep)
            XCTAssertEqual(decide(trigger, precise: false, age: 800_000), .keep)
        }
        XCTAssertEqual(decide(background: false), .keep)
        XCTAssertEqual(decide(.visit, background: false), .refresh)
    }

    func testOverlapAndAntimeridian() {
        XCTAssertEqual(region().radius, 1_560, accuracy: 0.01)
        XCTAssertEqual(decide(lon: 0.013), .keep)
        XCTAssertEqual(decide(lon: 0.015), .refresh)
        XCTAssertEqual(decide(region: region(179_999_000), lon: -179.999), .keep)
        XCTAssertEqual(decide(region: region(-179_999_000), lon: 179.999), .keep)
        XCTAssertEqual(decide(region: region(latitude: 60_000_000), lat: 60, lon: 0.02), .keep)
        XCTAssertEqual(decide(region: region(latitude: 60_000_000), lat: 60, lon: 0.04), .refresh)
    }

    func testRejectsStaleUncertainAndInvalidLocations() {
        for age in [-6.0, 91, .infinity, .nan] {
            XCTAssertEqual(decide(fixAge: age), .retryOnVisit)
        }
        for value in [-1.0, 251, .nan, .infinity] {
            XCTAssertEqual(decide(accuracy: value), .retryOnVisit)
        }
        XCTAssertEqual(decide(region: region(radius: 150), accuracy: 80), .retryOnVisit)
        XCTAssertEqual(decide(lat: .nan), .retryOnVisit)
        XCTAssertEqual(decide(lon: 181), .retryOnVisit)
    }

    func testMovementIsOnlyARecentNearBoundaryHint() {
        let area = region()
        func mayLeave(_ lon: Double, accuracy: Double = 500, age: Double = 1, savedAge: Double = 300) -> Bool {
            area.movementMayLeave(latitude: 0, longitude: lon, accuracy: accuracy,
                timestamp: now.addingTimeInterval(-age), saved: now.addingTimeInterval(-savedAge), now: now)
        }
        XCTAssertFalse(mayLeave(0.001))
        XCTAssertTrue(mayLeave(0.013))
        XCTAssertTrue(mayLeave(0.03, accuracy: 12))
        XCTAssertFalse(mayLeave(0.03, accuracy: 2_001))
        XCTAssertFalse(mayLeave(0.03, accuracy: -1))
        XCTAssertFalse(mayLeave(0.03, age: 91))
        XCTAssertFalse(mayLeave(0.03, savedAge: 119))
        XCTAssertEqual(decide(lon: 0.03, accuracy: 500), .retryOnVisit)
    }

    func testRefreshOnlyWhenDueAndLimitRapidBackgroundDownloads() {
        XCTAssertEqual(decide(.visit, lon: 0, age: 604_799), .keep)
        XCTAssertEqual(decide(.visit, lon: 0, age: 604_800), .refresh)
        XCTAssertEqual(decide(.exit, lon: 0, age: 604_800), .keep)
        XCTAssertEqual(decide(age: 119), .retryOnVisit)
        XCTAssertEqual(decide(.visit, age: 119), .refresh)
        XCTAssertEqual(decide(age: 120), .refresh)
    }
}
