import Foundation

/// Metadata stays on the API endpoint. Only download requests may redirect to GitHub's asset hosts.
private final class AssetRedirects: NSObject, URLSessionTaskDelegate {
    static let hosts = ["release-assets.githubusercontent.com", "objects.githubusercontent.com",
                        "github-releases.githubusercontent.com"]

    static func allows(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host, hosts.contains(host),
              url.user == nil, url.password == nil, url.port == nil else { return false }
        return true
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        let download = task.originalRequest?.url?.host == "github.com"
        completionHandler(download && Self.allows(request.url) ? request : nil)
    }
}

final class ReleaseHTTP {
    private let session: URLSession

    init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 300
        session = URLSession(configuration: configuration, delegate: AssetRedirects(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    func read(_ request: URLRequest, limit: Int) async throws -> (Data, URLResponse) {
        var data = Data()
        let response = try await transfer(request, limit: limit, offset: 0) { bytes, _ in data.append(bytes) }
        return (data, response)
    }

    @discardableResult
    func transfer(_ request: URLRequest, limit: Int, offset: Int,
                  write: (Data, Int) throws -> Void) async throws -> HTTPURLResponse {
        try Task.checkCancellation()
        var ranged = request
        if offset > 0 { ranged.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        let (stream, response) = try await session.bytes(for: ranged)
        defer { stream.task.cancel() }
        guard let http = response as? HTTPURLResponse,
              http.url == request.url || (request.url?.host == "github.com" && AssetRedirects.allows(http.url))
        else { throw UpdateError.invalidResponse }

        var position = 0
        if http.statusCode == 206, offset > 0,
           http.value(forHTTPHeaderField: "Content-Range") == "bytes \(offset)-\(limit - 1)/\(limit)" {
            position = offset
        } else if http.statusCode != 200 {
            throw UpdateError.invalidResponse
        }
        guard response.expectedContentLength <= limit - position else { throw UpdateError.invalidResponse }

        // Never trust Content-Length alone, including for chunked responses.
        var chunk = Data()
        for try await byte in stream {
            guard position + chunk.count < limit else { throw UpdateError.invalidResponse }
            chunk.append(byte)
            if chunk.count == 64 * 1024 {
                try Task.checkCancellation()
                try write(chunk, position)
                position += chunk.count
                chunk.removeAll(keepingCapacity: true)
            }
        }
        try Task.checkCancellation()
        if !chunk.isEmpty { try write(chunk, position) }
        return http
    }
}
