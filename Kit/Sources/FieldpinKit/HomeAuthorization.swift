import CryptoKit
import Foundation

/// One authorization attempt, owned by the system sign-in sheet. The client
/// identifier is a public static document that lists the app's callback URL.
public struct HomeAuthorization: Sendable {
    public static let callbackScheme = "com.bradleyseanf.fieldpin"
    static let redirect = callbackScheme + "://home/authorized"
    static let client = "https://raw.githubusercontent.com/bradleyseanf/fieldpin-ios/745af78d1486bd8b9621b633abddbf3b3754a873/docs/home-assistant.html"

    let address: HomeAddress
    private let state: String
    private let verifier: String
    public let url: URL

    public init(server: HomeAddress) throws {
        address = server
        state = Self.randomProof()
        verifier = Self.randomProof()
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        var components = URLComponents(url: server.origin.appending(path: "auth/authorize"),
                                       resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "client_id", value: Self.client),
            URLQueryItem(name: "redirect_uri", value: Self.redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        guard let url = components?.url else { throw ServiceError.invalidAddress }
        self.url = url
    }

    private static func randomProof() -> String {
        var source = SystemRandomNumberGenerator()
        return base64URL(Data((0..<32).map { _ in UInt8.random(in: 0...255, using: &source) }))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    func exchangeRequest(_ callback: URL) throws -> URLRequest {
        guard callback.absoluteString.utf8.count < 4096,
              let parts = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              parts.scheme == Self.callbackScheme, parts.percentEncodedHost == "home",
              parts.port == nil, parts.user == nil, parts.password == nil,
              parts.percentEncodedPath == "/authorized", parts.fragment == nil,
              let items = parts.queryItems, !items.contains(where: { $0.name == "error" }),
              items.filter({ $0.name == "state" }).count == 1,
              items.first(where: { $0.name == "state" })?.value == state,
              items.filter({ $0.name == "code" }).count == 1,
              let code = items.first(where: { $0.name == "code" })?.value,
              (1...2048).contains(code.utf8.count), code.utf8.allSatisfy({ (33...126).contains($0) })
        else { throw ServiceError.denied }
        return Self.post(address.origin, fields: [
            ("grant_type", "authorization_code"), ("client_id", Self.client),
            ("code", code), ("code_verifier", verifier)
        ])
    }

    public func complete(_ callback: URL) async throws -> HomeEndpoint {
        let request = try exchangeRequest(callback)
        let response = try await PrivateHTTP.home(request, limit: 24_576)
        return try Self.decode(response, origin: address.origin, refresh: nil)
    }

    static func post(_ origin: URL, path: String = "auth/token", fields: [(String, String)]) -> URLRequest {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let body = fields.map { key, value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: safe) ?? "")
        }.joined(separator: "&")
        var request = URLRequest(url: origin.appending(path: path), timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(body.utf8)
        return request
    }

    static func decode(_ data: Data, origin: URL, refresh: String?, now: Date = Date()) throws -> HomeEndpoint {
        struct Reply: Decodable {
            let access_token: String
            let refresh_token: String?
            let expires_in: Int
            let token_type: String
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data),
              reply.token_type.lowercased() == "bearer", (1...86_400).contains(reply.expires_in),
              let renewed = reply.refresh_token ?? refresh else { throw ServiceError.badData }
        return try HomeEndpoint(address: origin.absoluteString, token: reply.access_token, refresh: renewed,
                                expires: now.addingTimeInterval(Double(reply.expires_in)))
    }
}
