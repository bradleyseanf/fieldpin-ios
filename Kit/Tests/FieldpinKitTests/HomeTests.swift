import XCTest
@testable import FieldpinKit

final class HomeTests: XCTestCase {
    let temporary = UUID().uuidString

    func testOnlyDirectHTTPS() throws {
        for bad in ["https://me:secret@example.org", "http://home.local", "https://example.org/a",
                    "https://example.org:0/", "https://host/#where", "https://example.org/?x=1",
                    "https://ex ample.com", "https://ex%40home.local", "https://example.org\\@host"] {
            XCTAssertThrowsError(try HomeEndpoint(address: bad, token: temporary))
        }
        XCTAssertThrowsError(try HomeEndpoint(address: "https://home.local", token: temporary + "\nTest: xx"))
        let endpoint = try HomeEndpoint(address: "https://home.example:8123/", token: temporary)
        let bytes = try JSONEncoder().encode(endpoint)
        XCTAssertEqual(try JSONDecoder().decode(HomeEndpoint.self, from: bytes), endpoint)
    }

    func testOnlySupportedEntities() throws {
        let home = Data(#"[{"entity_id":"lock.front","state":"locked"},{"entity_id":"light.lamp","state":"on","attributes":{"friendly_name":"Entrée","brightness":204}},{"entity_id":"binary_sensor.office","state":"off"},{"entity_id":"alarm_control_panel.hall","state":"armed"}]"#.utf8)
        let favorites = try HomeEndpoint.readList(home)
        XCTAssertEqual(favorites.count, 2)
        XCTAssertEqual(favorites.first?.watchName, "Entree")
        XCTAssertEqual(favorites.first?.dimmable, true)
        XCTAssertNil(Favorite(id: "switch.power/off", name: ""))
        XCTAssertNil(Favorite(id: "switch.power.other", name: ""))
        XCTAssertNil(Favorite(id: "script.anything", name: ""))
    }

    func testExplicitServicesAndReadOnlySensors() throws {
        let endpoint = try HomeEndpoint(address: "https://home.example", token: temporary)
        let sensor = try snapshot("sensor.thermometer", state: "21", modes: [])
        XCTAssertThrowsError(try endpoint.service(sensor, change: .power(true)))
        let lamp = try snapshot("light.lamp", modes: ["brightness"])
        XCTAssertThrowsError(try endpoint.service(lamp, change: .brightness(101)))
        let command = try endpoint.service(lamp, change: .brightness(33))
        XCTAssertEqual(command.httpMethod, "POST")
        XCTAssertEqual(command.url?.absoluteString, "https://home.example/api/services/light/turn_on")
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(command.httpBody)) as? [String: Any])
        XCTAssertEqual(body["entity_id"] as? String, "light.lamp")
        XCTAssertEqual(body["brightness_pct"] as? Int, 33)
        XCTAssertEqual(try endpoint.service(lamp, change: .power(false)).url?.lastPathComponent, "turn_off")
        XCTAssertFalse(command.url!.absoluteString.contains(temporary))
    }

    private func snapshot(_ id: String, state: String = "on", modes: [String], hs: [Double]? = nil) throws -> HomeState {
        var attributes: [String: Any] = ["supported_color_modes": modes, "brightness": 128]
        attributes["hs_color"] = hs
        let item: [String: Any] = ["entity_id": id, "state": state, "attributes": attributes]
        let bytes = try JSONSerialization.data(withJSONObject: item)
        let entity = try JSONDecoder().decode(EntityState.self, from: bytes)
        return HomeState(entity: entity, favorite: try XCTUnwrap(entity.favorite))
    }

    func testColorFollowsActualCapabilities() throws {
        let endpoint = try HomeEndpoint(address: "https://home.example", token: temporary)
        let pink = try XCTUnwrap(LightColor(hue: 314, saturation: 72))
        for mode in ["rgb", "rgbw", "rgbww", "hs", "xy"] {
            let off = try snapshot("light.desk", state: "off", modes: [mode])
            XCTAssertEqual(off.watchColor, -2)
            XCTAssertTrue(off.canDim)
            XCTAssertEqual(off.watchRow.count, 5)
            let request = try endpoint.service(off, change: .color(pink))
            let bytes = try XCTUnwrap(request.httpBody)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            XCTAssertEqual(body["hs_color"] as? [Int], [314, 72])
            XCTAssertEqual(body.count, 2)
            XCTAssertEqual(body["entity_id"] as? String, "light.desk")
            XCTAssertEqual(request.url?.path, "/api/services/light/turn_on")
        }
        for mode in ["brightness", "white", "color_temp", "onoff", "other"] {
            let white = try snapshot("light.desk", modes: [mode], hs: [1, 2])
            XCTAssertEqual(white.watchColor, -1)
            XCTAssertThrowsError(try endpoint.service(white, change: .color(pink)))
        }
        let unavailable = try snapshot("light.desk", state: "unavailable", modes: ["rgb"])
        XCTAssertThrowsError(try endpoint.service(unavailable, change: .brightness(22)))
        XCTAssertThrowsError(try endpoint.service(unavailable, change: .color(pink)))
        let fan = try snapshot("fan.desk", modes: ["rgb"])
        XCTAssertThrowsError(try endpoint.service(fan, change: .color(pink)))
    }

    func testReadBackChecksLevelAndHue() throws {
        let state = try snapshot("light.bed", modes: ["xy"], hs: [359.8, 82.8])
        XCTAssertEqual(state.watchColor, 83)
        XCTAssertTrue(HomeChange.brightness(51).confirmed(by: state))
        XCTAssertFalse(HomeChange.brightness(77).confirmed(by: state))
        let same = try XCTUnwrap(LightColor(hue: 357, saturation: 80))
        let other = try XCTUnwrap(LightColor(hue: 182, saturation: 80))
        XCTAssertTrue(HomeChange.color(same).confirmed(by: state))
        XCTAssertFalse(HomeChange.color(other).confirmed(by: state))
        XCTAssertNil(try snapshot("light.bed", modes: ["hs"], hs: [361, 12]).color)
        XCTAssertNil(try snapshot("light.bed", modes: ["hs"], hs: [-2, 343]).color)
    }

    func testWheelUsesTheSameOrientationAsRoomtap() throws {
        XCTAssertNil(LightColor(wheelX: .infinity, wheelY: 0))
        XCTAssertNil(LightColor(wheelX: 0, wheelY: .nan))
        XCTAssertEqual(LightColor(wheelX: 1, wheelY: 0)?.hue, 0)
        XCTAssertEqual(LightColor(wheelX: 0, wheelY: -1)?.hue, 90)
        XCTAssertEqual(LightColor(wheelX: -10, wheelY: 0)?.saturation, 100)
        XCTAssertEqual(LightColor(wheelX: 0, wheelY: 0)?.saturation, 0)
        for degrees in 0..<360 {
            let color = try XCTUnwrap(LightColor(hue: degrees, saturation: 65))
            let point = color.wheelPoint
            XCTAssertEqual(LightColor(wheelX: point.x, wheelY: point.y), color)
        }
    }

    func testCombinedLightControlSendsOneRequestAndChecksBothValues() throws {
        let endpoint = try HomeEndpoint(address: "https://home.example", token: temporary)
        let lamp = try snapshot("light.desk", modes: ["hs"], hs: [224, 74])
        let white = try snapshot("light.desk", modes: ["brightness"])
        let blue = try XCTUnwrap(LightColor(hue: 224, saturation: 74))
        let change = HomeChange.light(color: blue, brightness: 50)
        let request = try endpoint.service(lamp, change: change)
        let bytes = try XCTUnwrap(request.httpBody)
        let data = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual(data["hs_color"] as? [Int], [224, 74])
        XCTAssertEqual(data["brightness_pct"] as? Int, 50)
        XCTAssertEqual(data.count, 3)
        XCTAssertEqual(data["entity_id"] as? String, "light.desk")
        XCTAssertTrue(change.confirmed(by: lamp))
        XCTAssertFalse(HomeChange.light(color: blue, brightness: 60).confirmed(by: lamp))
        XCTAssertFalse(try change.confirmed(by: snapshot("light.desk", modes: ["hs"], hs: [110, 74])))
        XCTAssertThrowsError(try endpoint.service(white, change: change))
        XCTAssertThrowsError(try endpoint.service(lamp, change: .light(color: blue, brightness: 0)))
        XCTAssertThrowsError(try endpoint.service(lamp, change: .light(color: blue, brightness: 101)))
    }

    func testWatchCannotTargetArbitraryDevicesOrColors() throws {
        let pink = try XCTUnwrap(LightColor(hue: 314, saturation: 72))
        func message(_ index: Int, _ color: Any, from peer: Peer = .roomtap) -> Packet? {
            Packet(["op": "color", "t": 500, "v": 1, "sid": 44, "id": 1, "i": index, "x": color], from: peer, now: 500)
        }
        XCTAssertEqual(message(2, pink.packed)?.homeChange, .color(pink))
        XCTAssertNotNil(message(0, 0))
        XCTAssertNotNil(message(7, 36359))
        XCTAssertNil(message(8, 0))
        XCTAssertNil(message(0, 36360))
        XCTAssertNil(message(0, -1))
        XCTAssertNil(message(1, true))
        XCTAssertNil(message(1, "light.kitchen"))
        XCTAssertNil(message(1, 1, from: .stillcue))
        XCTAssertNil(message(1, 1, from: .wayloom))
    }

    func testWatchRowsOnlyHaveUserFacingState() throws {
        let data = Data(#"{"entity_id":"light.actual_id","state":"on","attributes":{"friendly_name":"Desk","brightness":128}}"#.utf8)
        let entity = try JSONDecoder().decode(EntityState.self, from: data)
        let row = HomeState(entity: entity, favorite: try XCTUnwrap(entity.favorite)).watchRow
        XCTAssertEqual(row[0] as? String, "Desk")
        XCTAssertEqual(row[3] as? Int, 50)
        XCTAssertFalse(String(describing: row).contains("actual_id"))
    }
}
