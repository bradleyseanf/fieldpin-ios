import Foundation

public enum ServiceError: LocalizedError {
    case invalidAddress, invalidToken, denied, unsupported, unavailable, rejected, tooLarge, badData, invalidCommand

    public var errorDescription: String? {
        switch self {
        case .invalidAddress: return "Enter a local IP or an HTTPS domain without a path."
        case .invalidToken: return "Sign in to Home Assistant again."
        case .denied: return "Home Assistant denied access. Sign in again."
        case .unsupported: return "Check the Home Assistant address and port."
        case .unavailable: return "Can’t reach the server. Check your connection."
        case .rejected: return "The server declined the request."
        case .tooLarge: return "The response is too large."
        case .badData: return "The response couldn’t be read."
        case .invalidCommand: return "This action isn’t available."
        }
    }
}

private final class DirectOnly: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}

/// One ephemeral session per request. Avoid follow-on requests to other origins,
/// cached Home Assistant responses and global credential or cookie stores.
public enum PrivateHTTP {
    public static func load(_ request: URLRequest, limit: Int) async throws -> Data {
        guard request.url?.scheme == "https" else { throw ServiceError.invalidAddress }
        return try await perform(request, limit: limit)
    }

    static func home(_ request: URLRequest, limit: Int) async throws -> Data {
        guard let url = request.url, url.scheme == "https" || HomeAddress.isPrivateHTTP(url) else {
            throw ServiceError.invalidAddress
        }
        var request = request
        if url.scheme == "http" { request.allowsCellularAccess = false }
        return try await perform(request, limit: limit)
    }

    private static func perform(_ request: URLRequest, limit: Int) async throws -> Data {
        try Task.checkCancellation()
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForResource = request.timeoutInterval + 4
        let session = URLSession(configuration: config, delegate: DirectOnly(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, http.url == request.url else {
                throw ServiceError.rejected
            }
            if http.statusCode == 401 || http.statusCode == 403 { throw ServiceError.denied }
            if [404, 405].contains(http.statusCode) { throw ServiceError.unsupported }
            if http.statusCode == 400 && request.url?.path == "/auth/token" { throw ServiceError.denied }
            guard (200..<300).contains(http.statusCode) else { throw ServiceError.rejected }
            guard response.expectedContentLength <= Int64(limit) else { throw ServiceError.tooLarge }
            var data = Data()
            data.reserveCapacity(min(limit, max(0, Int(response.expectedContentLength))))
            for try await byte in bytes {
                guard data.count < limit else { throw ServiceError.tooLarge }
                if data.count & 8191 == 0 { try Task.checkCancellation() }
                data.append(byte)
            }
            return data
        } catch let error as ServiceError { throw error }
        catch is CancellationError { throw CancellationError() }
        catch { throw ServiceError.unavailable }
    }
}
