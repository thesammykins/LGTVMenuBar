import Foundation

enum AudioControlError: LocalizedError {
    case invalidHost
    case http(Int)
    case rejected(Int)
    case invalidReply
    case invalidRange
    case unconfirmed

    var errorDescription: String? {
        switch self {
        case .invalidHost: "Enter the audio device’s hostname or IP address."
        case .http(let status): "The audio device returned HTTP \(status)."
        case .rejected(let code): "MusicCast rejected the request (code \(code))."
        case .invalidReply: "The audio device returned an invalid response."
        case .invalidRange: "MusicCast didn’t report a usable volume range and limit."
        case .unconfirmed: "The audio device didn’t confirm the change."
        }
    }
}

struct AudioHTTP: Sendable {
    let host: String
    let port: Int

    func request(_ path: String, query: URLQueryItem? = nil) throws -> URLRequest {
        guard (1...65535).contains(port), !host.isEmpty,
              host.rangeOfCharacter(from: CharacterSet(charactersIn: "@/?#%\\").union(.whitespacesAndNewlines)) == nil
        else { throw AudioControlError.invalidHost }
        var parts = URLComponents()
        parts.scheme = "http"
        parts.host = host
        parts.port = port
        parts.path = path
        parts.queryItems = query.map { [$0] }
        guard let url = parts.url, url.host == host else {
            throw AudioControlError.invalidHost
        }
        return URLRequest(url: url)
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        // MusicCast writes are GETs. Neither a command nor its readback may use cached data.
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 2
        configuration.timeoutIntervalForResource = 3
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }()

    func send(_ request: URLRequest) async throws -> Data {
        try Task.checkCancellation()
        let (bytes, response) = try await Self.session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse else { throw AudioControlError.invalidReply }
        guard http.statusCode == 200 else { throw AudioControlError.http(http.statusCode) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 512 * 1024 else { throw AudioControlError.invalidReply }
            data.append(byte)
        }
        return data
    }
}
