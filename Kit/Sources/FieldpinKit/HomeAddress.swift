import Foundation
import Network

/// A Home Assistant connection always targets one origin. A naked private
/// address uses the standard installation port. Never retry HTTPS as HTTP.
public struct HomeAddress: Equatable, Sendable {
    public let origin: URL
    public var localHTTP: Bool { origin.scheme == "http" }

    public init(_ input: String) throws {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let explicit = text.contains("://")
        guard !text.isEmpty, text.utf8.count <= 320,
              text.utf8.allSatisfy({ (33...126).contains($0) }),
              text.rangeOfCharacter(from: CharacterSet(charactersIn: "%\\@?#")) == nil,
              !text.hasSuffix(":"), !text.hasSuffix(":/"),
              let parsed = URLComponents(string: explicit ? text : "https://" + text),
              let host = parsed.host?.lowercased(), !host.isEmpty,
              parsed.user == nil, parsed.password == nil, parsed.query == nil,
              parsed.fragment == nil, parsed.path == "" || parsed.path == "/",
              (1...65535).contains(parsed.port ?? 443) else { throw ServiceError.invalidAddress }

        let name = !explicit && host == "homeassistant" ? "homeassistant.local" : host
        let local = try Self.privateHost(name)
        let scheme = explicit ? parsed.scheme?.lowercased() :
            (local && parsed.port != 443 ? "http" : "https")
        guard scheme == "https" || (local && scheme == "http") else { throw ServiceError.invalidAddress }
        var root = URLComponents()
        root.scheme = scheme
        root.host = name
        root.port = parsed.port ?? (!explicit && scheme == "http" ? 8123 : nil)
        guard let url = root.url, url.host != nil else { throw ServiceError.invalidAddress }
        origin = url
    }

    private static func privateHost(_ host: String) throws -> Bool {
        if host.hasPrefix("[") && host.hasSuffix("]") {
            guard let ip = IPv6Address(String(host.dropFirst().dropLast())) else { throw ServiceError.invalidAddress }
            return ip.rawValue[0] & 0xfe == 0xfc
        }
        if let ip = IPv4Address(host) {
            let b = ip.rawValue
            guard b.map(String.init).joined(separator: ".") == host else { throw ServiceError.invalidAddress }
            return b[0] == 10 || (b[0] == 172 && (16...31).contains(b[1])) || (b[0] == 192 && b[1] == 168)
        }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard host.utf8.count <= 253, !host.allSatisfy({ $0.isNumber || $0 == "." }),
              labels.allSatisfy({ part in
                  !part.isEmpty && part.utf8.count <= 63 && part.first != "-" && part.last != "-" &&
                  part.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
              }) else { throw ServiceError.invalidAddress }
        return labels.count > 1 && labels.last == "local"
    }

    static func isPrivateHTTP(_ url: URL) -> Bool {
        guard url.scheme == "http", let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, url.fragment == nil, url.query == nil else { return false }
        return (try? privateHost(host)) == true
    }
}
