import CryptoKit
import XCTest
@testable import FieldpinKit

final class HomeAuthorizationTests: XCTestCase {
    func testLocalAndRemoteOrigins() throws {
        let examples = [
            "192.168.1.8": "http://192.168.1.8:8123",
            "10.0.0.2:8321": "http://10.0.0.2:8321",
            "172.31.255.1:443": "https://172.31.255.1:443",
            "homeassistant.local": "http://homeassistant.local:8123",
            "homeassistant": "http://homeassistant.local:8123",
            "http://hub.local:8123/": "http://hub.local:8123",
            "http://[fd00::12]:8123": "http://[fd00::12]:8123",
            "https://192.168.1.8": "https://192.168.1.8",
            " home.example.org ": "https://home.example.org",
            "Home.Example:8123": "https://home.example:8123"
        ]
        for (input, output) in examples {
            XCTAssertEqual(try HomeAddress(input).origin.absoluteString, output, input)
        }
        for invalid in ["", "http://remote.example", "http://home.local.example.com", "http://localhost",
                        "http://172.32.0.2", "http://172.15.0.2", "http://169.254.169.254", "http://[::1]",
                        "http://192.168.1.300", "http://010.0.0.1", "ftp://192.168.0.1", "http://127.0.0.1",
                        "https://user@server.local", "https://home.example/path", "abc.com?key=value",
                        "home.example#", "home.example:", "home.example:65536", "home.example:0",
                        "https://host.local%00", "192.168.0.2\\@outside.com", "a..local"] {
            XCTAssertThrowsError(try HomeAddress(invalid), invalid)
        }
    }

    func testSystemCallbackAndCodeVerifier() throws {
        let login = try HomeAuthorization(server: HomeAddress("hub.example"))
        let query = try XCTUnwrap(URLComponents(url: login.url, resolvingAgainstBaseURL: false)?.queryItems)
        func value(_ name: String) throws -> String { try XCTUnwrap(query.first { $0.name == name }?.value) }
        XCTAssertEqual(login.url.host, "hub.example")
        XCTAssertEqual(login.url.path, "/auth/authorize")
        XCTAssertEqual(try value("redirect_uri"), HomeAuthorization.redirect)
        XCTAssertEqual(try value("code_challenge_method"), "S256")
        XCTAssertNil(query.first { $0.name == "code_verifier" })
        let state = try value("state")
        let callback = try XCTUnwrap(URL(string: HomeAuthorization.redirect + "?code=a%2Bb%26c%3Dd&state=" + state))
        let request = try login.exchangeRequest(callback)
        XCTAssertEqual(request.url?.absoluteString, "https://hub.example/auth/token")
        XCTAssertEqual(request.httpMethod, "POST")
        let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
        XCTAssertTrue(body.contains("code=a%2Bb%26c%3Dd"))
        let verifier = try XCTUnwrap(body.components(separatedBy: "code_verifier=").last)
        XCTAssertEqual(verifier.count, 43)
        let expected = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        XCTAssertEqual(try value("code_challenge"), expected)
        let second = try HomeAuthorization(server: HomeAddress("hub.example"))
        XCTAssertThrowsError(try second.exchangeRequest(callback))
    }

    func testRejectsWrongOriginStateAndDuplicateValues() throws {
        let login = try HomeAuthorization(server: HomeAddress("hub.example"))
        let items = try XCTUnwrap(URLComponents(url: login.url, resolvingAgainstBaseURL: false)?.queryItems)
        let state = try XCTUnwrap(items.first { $0.name == "state" }?.value)
        let good = HomeAuthorization.redirect
        let params = "?code=temporary&state=" + state
        for uri in ["fieldpin-ciq://home/authorized" + params, good + "/extra" + params,
                    good + "?code=a&state=other", good + params + "&state=" + state,
                    good + params + "&code=b", good + params + "&error=access_denied", good + params + "#code=b",
                    good + "?state=" + state, "com.bradleyseanf.fieldpin://home:80/authorized" + params,
                    "com.bradleyseanf.fieldpin://home@wrong/authorized" + params] {
            XCTAssertThrowsError(try login.exchangeRequest(XCTUnwrap(URL(string: uri))))
        }
    }

    func testKeychainRoundTripAndRefreshWindow() throws {
        let origin = try HomeAddress("homeassistant.local").origin
        let now = Date()
        let temporary = UUID().uuidString
        var response: [String: Any] = ["token_type": "Bearer", "access_token": UUID().uuidString, "expires_in": 1800]
        func decode(_ refresh: String?) throws -> HomeEndpoint {
            try HomeAuthorization.decode(JSONSerialization.data(withJSONObject: response),
                                         origin: origin, refresh: refresh, now: now)
        }
        XCTAssertThrowsError(try decode(nil))
        response["refresh_token"] = temporary
        let endpoint = try decode(nil)
        XCTAssertFalse(endpoint.needsRefresh(at: now))
        XCTAssertTrue(endpoint.needsRefresh(at: now.addingTimeInterval(1750)))
        XCTAssertEqual(try JSONDecoder().decode(HomeEndpoint.self, from: JSONEncoder().encode(endpoint)), endpoint)
        let request = try endpoint.refreshRequest()
        XCTAssertEqual(request.url?.absoluteString, "http://homeassistant.local:8123/auth/token")
        XCTAssertTrue(String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self).contains(temporary))
        response["refresh_token"] = nil
        XCTAssertEqual(try decode(temporary), endpoint)
        response["expires_in"] = -10
        XCTAssertThrowsError(try decode(temporary))
    }
}
