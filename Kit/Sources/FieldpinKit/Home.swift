import Foundation

public struct HomeEndpoint: Codable, Equatable, Sendable {
    public let origin: URL
    private let token: String

    public init(address: String, token: String) throws {
        let host = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard host.utf8.count < 320, host.utf8.allSatisfy({ (33...126).contains($0) }),
              !host.contains("%"), !host.contains("\\"), !host.contains("@"),
              let parts = URLComponents(string: host), parts.scheme?.lowercased() == "https",
              let name = parts.host, !name.isEmpty,
              parts.user == nil, parts.password == nil, parts.fragment == nil, parts.query == nil,
              parts.path.isEmpty || parts.path == "/", (1...65535).contains(parts.port ?? 443)
        else { throw ServiceError.invalidAddress }
        var root = URLComponents()
        root.scheme = "https"
        root.host = name
        root.port = parts.port
        guard let url = root.url, url.host != nil else { throw ServiceError.invalidAddress }
        let value = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (16...4096).contains(value.utf8.count),
              value.utf8.allSatisfy({ (33...126).contains($0) && $0 != 34 && $0 != 92 })
        else { throw ServiceError.invalidToken }
        origin = url
        self.token = value
    }

    private enum CodingKeys: String, CodingKey { case origin, token }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(address: values.decode(String.self, forKey: .origin), token: values.decode(String.self, forKey: .token))
    }

    private func request(_ path: String, timeout: Double = 8) -> URLRequest {
        var request = URLRequest(url: origin.appendingPathComponent("api").appendingPathComponent(path),
                                 timeoutInterval: timeout)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    public func entities() async throws -> [Favorite] {
        let bytes = try await PrivateHTTP.load(request("states", timeout: 20), limit: 12_000_000)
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
        let bytes = try await PrivateHTTP.load(request("states/" + favorite.id), limit: 196_608)
        guard let dto = try? JSONDecoder().decode(EntityState.self, from: bytes),
              dto.id == favorite.id else { throw ServiceError.badData }
        return HomeState(entity: dto, favorite: favorite)
    }

    func service(_ favorite: Favorite, power: Bool, percent: Int?) throws -> URLRequest {
        guard let domain = Favorite.kind(for: favorite.id), domain.canControl else {
            throw ServiceError.invalidCommand
        }
        var payload: [String: Any] = ["entity_id": favorite.id]
        if let percent {
            guard power, domain == .light, favorite.dimmable, (1...100).contains(percent) else {
                throw ServiceError.invalidCommand
            }
            payload["brightness_pct"] = percent
        }
        let action = power ? "turn_on" : "turn_off"
        var request = request("services/\(domain.rawValue)/\(action)")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        return request
    }

    public func apply(_ favorite: Favorite, power: Bool, percent: Int? = nil) async throws -> HomeState {
        let command = try service(favorite, power: power, percent: percent)
        _ = try await PrivateHTTP.load(command, limit: 524_288)
        try await Task.sleep(nanoseconds: 240_000_000)
        var result = try await state(of: favorite)
        if result.isOn != power {
            try await Task.sleep(nanoseconds: 650_000_000)
            result = try await state(of: favorite)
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
        let unit: String?
        enum CodingKeys: String, CodingKey {
            case name = "friendly_name", brightness, modes = "supported_color_modes", unit = "unit_of_measurement"
        }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            name = try? values.decode(String.self, forKey: .name)
            brightness = try? values.decode(Int.self, forKey: .brightness)
            modes = try? values.decode([String].self, forKey: .modes)
            unit = try? values.decode(String.self, forKey: .unit)
        }
    }

    var favorite: Favorite? {
        let canDim = attributes?.modes?.contains(where: { !["unknown", "onoff"].contains($0) }) == true
        return Favorite(id: id, name: attributes?.name ?? "", dimmable: canDim || attributes?.brightness != nil)
    }
}

public struct HomeState: Equatable, Sendable {
    public let favorite: Favorite
    public let isOn: Bool?
    public let level: Int?
    public let reading: String
    public let available: Bool

    init(entity: EntityState, favorite: Favorite) {
        self.favorite = favorite
        let on = entity.state == "on" ? true : entity.state == "off" ? false : nil
        isOn = on
        let valid = !["unknown", "unavailable", ""].contains(entity.state)
        available = valid && (!favorite.kind.canControl || on != nil)
        if favorite.dimmable, on == true, let raw = entity.attributes?.brightness, (0...255).contains(raw) {
            level = Int((Double(raw) / 2.55).rounded())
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
        reading = "Unavailable"
        available = false
    }

    public var watchRow: [Any] {
        let flag = available && favorite.kind.canControl ? (isOn == true ? 1 : 0) : -1
        return [favorite.watchName, favorite.kind.wireCode, flag, favorite.dimmable ? (level ?? 0) : -1, reading]
    }
}
