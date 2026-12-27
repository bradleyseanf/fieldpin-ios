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
        let sensor = try XCTUnwrap(Favorite(id: "sensor.thermometer", name: "Room"))
        XCTAssertThrowsError(try endpoint.service(sensor, power: true, percent: nil))
        let lamp = try XCTUnwrap(Favorite(id: "light.lamp", name: "Lamp", dimmable: true))
        XCTAssertThrowsError(try endpoint.service(lamp, power: true, percent: 101))
        let command = try endpoint.service(lamp, power: true, percent: 33)
        XCTAssertEqual(command.httpMethod, "POST")
        XCTAssertEqual(command.url?.absoluteString, "https://home.example/api/services/light/turn_on")
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(command.httpBody)) as? [String: Any])
        XCTAssertEqual(body["entity_id"] as? String, "light.lamp")
        XCTAssertEqual(body["brightness_pct"] as? Int, 33)
        XCTAssertEqual(try endpoint.service(lamp, power: false, percent: nil).url?.lastPathComponent, "turn_off")
        XCTAssertFalse(command.url!.absoluteString.contains(temporary))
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
