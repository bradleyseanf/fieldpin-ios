import Foundation

public struct HomeEndpoint: Codable, Equatable, Sendable {
    public let origin: URL
    private let token: String

    private let refresh: String?
    private let expires: Date?

    init(address: String, token: String, refresh: String? = nil, expires: Date? = nil) throws {
        let server = try HomeAddress(address)
        func valid(_ value: String) -> Bool {
            (16...4096).contains(value.utf8.count) &&
                value.utf8.allSatisfy({ (33...126).contains($0) && $0 != 34 && $0 != 92 })
        }
        guard valid(token), refresh.map(valid) ?? true, (refresh == nil) == (expires == nil),
              refresh != nil || !server.localHTTP else { throw ServiceError.invalidToken }
        origin = server.origin
        self.token = token
        self.refresh = refresh
        self.expires = expires
    }

    private enum CodingKeys: String, CodingKey { case origin, token, refresh, expires }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(address: values.decode(String.self, forKey: .origin),
                      token: values.decode(String.self, forKey: .token),
                      refresh: values.decodeIfPresent(String.self, forKey: .refresh),
                      expires: values.decodeIfPresent(Date.self, forKey: .expires))
    }

    public func needsRefresh(at now: Date = Date()) -> Bool {
        guard let expires else { return false }
        return expires.timeIntervalSince(now) < 60
    }

    func refreshRequest() throws -> URLRequest {
        guard let refresh else { throw ServiceError.denied }
        return HomeAuthorization.post(origin, fields: [
            ("grant_type", "refresh_token"), ("client_id", HomeAuthorization.client), ("refresh_token", refresh)
        ])
    }

    public func renewed() async throws -> HomeEndpoint {
        let data = try await PrivateHTTP.home(refreshRequest(), limit: 24_576)
        return try HomeAuthorization.decode(data, origin: origin, refresh: refresh)
    }

    public func revoke() async throws {
        guard let refresh else { throw ServiceError.denied }
        let request = HomeAuthorization.post(origin, path: "auth/revoke", fields: [("token", refresh)])
        do {
            _ = try await PrivateHTTP.home(request, limit: 8192)
        } catch ServiceError.unsupported {
            // Earlier Home Assistant releases used the token endpoint.
            let legacy = HomeAuthorization.post(origin, fields: [("token", refresh), ("action", "revoke")])
            _ = try await PrivateHTTP.home(legacy, limit: 8192)
        }
    }

    private func request(_ path: String, timeout: Double = 8) -> URLRequest {
        var request = URLRequest(url: origin.appendingPathComponent("api").appendingPathComponent(path),
                                 timeoutInterval: timeout)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    public func entities() async throws -> [Favorite] {
        let bytes = try await PrivateHTTP.home(request("states", timeout: 20), limit: 12_000_000)
        return try Self.readList(bytes)
    }

    static func readList(_ data: Data) throws -> [Favorite] {
        guard let states = try? JSONDecoder().decode([EntityState].self, from: data) else {
            throw ServiceError.badData
        }
        var seen = Set<String>()
        return states.compactMap { state -> Favorite? in
            guard seen.insert(state.id).inserted else { return nil }
            return state.favorite
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func state(of favorite: Favorite) async throws -> HomeState {
        guard Favorite.kind(for: favorite.id) != nil else { throw ServiceError.invalidCommand }
        let bytes = try await PrivateHTTP.home(request("states/" + favorite.id), limit: 196_608)
        guard let dto = try? JSONDecoder().decode(EntityState.self, from: bytes),
              dto.id == favorite.id else { throw ServiceError.badData }
        return HomeState(entity: dto, favorite: favorite)
    }

    func service(_ state: HomeState, change: HomeChange) throws -> URLRequest {
        guard change.allowed(on: state), let domain = Favorite.kind(for: state.favorite.id),
              domain.canControl else { throw ServiceError.invalidCommand }
        var payload: [String: Any] = ["entity_id": state.favorite.id]
        var action = "turn_on"
        switch change {
        case let .power(on): if !on { action = "turn_off" }
        case let .brightness(percent): payload["brightness_pct"] = percent
        case let .color(color): payload["hs_color"] = [color.hue, color.saturation]
        case let .light(color, brightness):
            payload["hs_color"] = [color.hue, color.saturation]
            payload["brightness_pct"] = brightness
        }
        var request = request("services/\(domain.rawValue)/\(action)")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        return request
    }

    /// Issue exactly one service call. Some bridges acknowledge immediately
    /// and report their original level for the first few hundred milliseconds.
    public func apply(_ change: HomeChange, to state: HomeState) async throws -> HomeState {
        let command = try service(state, change: change)
        try Task.checkCancellation()
        _ = try await PrivateHTTP.home(command, limit: 524_288)
        try await Task.sleep(nanoseconds: 220_000_000)
        var result = try await self.state(of: state.favorite)
        for delay in [400_000_000, 800_000_000] as [UInt64] {
            if change.confirmed(by: result) { break }
            try await Task.sleep(nanoseconds: delay)
            result = try await self.state(of: state.favorite)
        }
        return result
    }
}

public enum HomeKind: String, Codable, Sendable {
    case light, fan, outlet = "switch", helper = "input_boolean", sensor, binary = "binary_sensor"
    public var canControl: Bool { self != .sensor && self != .binary }
    public var wireCode: Int {
        switch self {
        case .light: return 1
        case .fan: return 2
        case .outlet: return 3
        case .helper: return 4
        case .sensor: return 5
        case .binary: return 6
        }
    }
}

public struct Favorite: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public var name: String
    public let dimmable: Bool
    public var kind: HomeKind { Self.kind(for: id) ?? .sensor }

    public init?(id: String, name: String, dimmable: Bool = false) {
        guard let domain = Self.kind(for: id) else { return nil }
        self.id = id
        self.name = Self.clean(name, length: 56, fallback: String(id.split(separator: ".").last ?? "Home"))
        self.dimmable = domain == .light && dimmable
    }

    static func kind(for id: String) -> HomeKind? {
        guard id.utf8.count <= 255, let dot = id.firstIndex(of: ".") else { return nil }
        let suffix = id[id.index(after: dot)...]
        guard !suffix.isEmpty, suffix.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }) else { return nil }
        return HomeKind(rawValue: String(id[..<dot]))
    }

    static func clean(_ raw: String, length: Int, fallback: String) -> String {
        let stripped = raw.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && !$0.properties.isBidiControl
        }
        let clean = String(String.UnicodeScalarView(stripped)).trimmingCharacters(in: .whitespacesAndNewlines)
        return String((clean.isEmpty ? fallback : clean).prefix(length))
    }

    public var watchName: String {
        let plain = name.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en"))
        let safe = String(plain.unicodeScalars.filter { (32...126).contains($0.value) })
        return Self.clean(safe, length: 20, fallback: String(id.split(separator: ".").last ?? "Home").replacingOccurrences(of: "_", with: " "))
    }
}

struct EntityState: Decodable {
    let id: String
    let state: String
    let attributes: Attributes?
    enum CodingKeys: String, CodingKey { case id = "entity_id", state, attributes }

    struct Attributes: Decodable {
        let name: String?
        let brightness: Int?
        let modes: [String]?
        let color: LightColor?
        let unit: String?
        enum CodingKeys: String, CodingKey {
            case hs = "hs_color"
            case name = "friendly_name", brightness, modes = "supported_color_modes", unit = "unit_of_measurement"
        }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            name = try? values.decode(String.self, forKey: .name)
            brightness = try? values.decode(Int.self, forKey: .brightness)
            color = LightColor(attributes: try? values.decode([Double].self, forKey: .hs))
            modes = try? values.decode([String].self, forKey: .modes)
            unit = try? values.decode(String.self, forKey: .unit)
        }
    }

    private static let colors: Set<String> = ["hs", "rgb", "rgbw", "rgbww", "xy"]
    var supportsColor: Bool { attributes?.modes?.contains(where: Self.colors.contains) == true }
    var canDim: Bool {
        supportsColor || attributes?.modes?.contains(where: { ["brightness", "color_temp", "white"].contains($0) }) == true
    }

    var favorite: Favorite? {
        return Favorite(id: id, name: attributes?.name ?? "", dimmable: canDim || attributes?.brightness != nil)
    }
}

public struct HomeState: Equatable, Sendable {
    public let favorite: Favorite
    public let isOn: Bool?
    public let level: Int?
    public let canDim: Bool
    public let supportsColor: Bool
    public let color: LightColor?
    public let reading: String
    public let available: Bool

    init(entity: EntityState, favorite: Favorite) {
        self.favorite = favorite
        let on = entity.state == "on" ? true : entity.state == "off" ? false : nil
        isOn = on
        let valid = !["unknown", "unavailable", ""].contains(entity.state)
        available = valid && (!favorite.kind.canControl || on != nil)
        // Re-evaluate capabilities on every read. Existing favorites gain
        // color controls without needing to be removed and added again.
        supportsColor = available && favorite.kind == .light && entity.supportsColor
        canDim = favorite.kind == .light && (entity.canDim ||
            (entity.attributes?.modes == nil && (favorite.dimmable || entity.attributes?.brightness != nil)))
        color = supportsColor ? entity.attributes?.color : nil
        if canDim, on == true, let raw = entity.attributes?.brightness, (0...255).contains(raw) {
            level = max(1, Int((Double(raw) / 2.55).rounded()))
        } else { level = nil }
        if !available { reading = "Unavailable" }
        else if let on { reading = on ? "On" : "Off" }
        else {
            let unit = entity.attributes?.unit ?? ""
            let text = entity.state + (unit.isEmpty ? "" : " " + unit)
            let plain = String(text.unicodeScalars.filter { (32...126).contains($0.value) || $0.value == 176 })
            reading = Favorite.clean(plain, length: 14, fallback: "See phone")
        }
    }

    public init(unavailable favorite: Favorite) {
        self.favorite = favorite
        isOn = nil
        level = nil
        canDim = false
        supportsColor = false
        color = nil
        reading = "Unavailable"
        available = false
    }

    // A separate list keeps the original five-column rows compatible.
    // A light can be color-capable without reporting a hue while off.
    public var watchColor: Int { supportsColor ? (color?.packed ?? -2) : -1 }

    public var watchRow: [Any] {
        let flag = available && favorite.kind.canControl ? (isOn == true ? 1 : 0) : -1
        return [favorite.watchName, favorite.kind.wireCode, flag, canDim ? (level ?? 0) : -1, reading]
    }
}
