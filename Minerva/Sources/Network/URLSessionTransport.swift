import Foundation
import MinervaCore

/// Darwin HTTP for MinervaCore: ephemeral (no cookies, no cache), never follows redirects, returns once headers
/// arrive and streams the body under a byte cap.
final class URLSessionTransport: HTTPTransport, @unchecked Sendable {
    private let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.urlCredentialStorage = nil
        configuration.waitsForConnectivity = false
        // The per-request timeout is an idle timeout; this bounds a server that trickles bytes (the default is
        // seven days), so one slow mirror can never hold the loading panel open indefinitely.
        configuration.timeoutIntervalForResource = 90
        session = URLSession(configuration: configuration)
    }

    func open(_ request: HTTPRequest) async throws -> HTTPResponse {
        var urlRequest = URLRequest(
            url: request.url,
            cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
            timeoutInterval: request.timeout
        )
        urlRequest.httpMethod = "GET"
        urlRequest.httpShouldHandleCookies = false
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        do {
            try Task.checkCancellation()
            let (bytes, response) = try await session.bytes(for: urlRequest, delegate: RedirectRefusal.shared)
            guard let http = response as? HTTPURLResponse else {
                bytes.task.cancel()
                throw TransportError.unreachable("The server did not answer over HTTP.")
            }
            return URLSessionResponse(http: http, bytes: bytes)
        } catch {
            throw Self.map(error)
        }
    }

    /// URLError.timedOut → .timedOut, cancellation of the calling Task → CancellationError, every other failure
    /// (including a URLSession cancellation the Task did not ask for) → .unreachable. A stray CancellationError
    /// would make the core abandon the whole search as superseded.
    static func map(_ error: Error) -> Error {
        if Task.isCancelled { return CancellationError() }
        switch error {
        case is CancellationError, is TransportError, is CatalogLimitError:
            return error
        case let urlError as URLError:
            return urlError.code == .timedOut
                ? TransportError.timedOut
                : TransportError.unreachable(urlError.localizedDescription)
        default:
            return TransportError.unreachable(error.localizedDescription)
        }
    }
}

/// Task delegate that hands every 3xx back to MinervaCore, which applies its own host allow-lists.
private final class RedirectRefusal: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = RedirectRefusal()

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// One open response. `body(limit:)` counts bytes as they stream and stops as soon as the cap is passed.
private final class URLSessionResponse: HTTPResponse, @unchecked Sendable {
    let status: Int
    let contentType: String?
    let expectedContentLength: Int64
    private let http: HTTPURLResponse
    private let bytes: URLSession.AsyncBytes

    init(http: HTTPURLResponse, bytes: URLSession.AsyncBytes) {
        self.http = http
        self.bytes = bytes
        status = http.statusCode
        contentType = http.value(forHTTPHeaderField: "Content-Type")
        expectedContentLength = http.expectedContentLength
    }

    func header(_ name: String) -> String? {
        http.value(forHTTPHeaderField: name)
    }

    func body(limit: Int) async throws -> Data {
        if expectedContentLength > Int64(limit) {
            close()
            throw CatalogLimitError.tooLarge
        }
        var data = Data()
        if expectedContentLength > 0 {
            data.reserveCapacity(Int(expectedContentLength))
        }
        do {
            var count = 0
            var chunk = [UInt8]()
            chunk.reserveCapacity(Self.chunkSize)
            for try await byte in bytes {
                count += 1
                if count > limit { throw CatalogLimitError.tooLarge }
                chunk.append(byte)
                if chunk.count == Self.chunkSize {
                    data.append(contentsOf: chunk)
                    chunk.removeAll(keepingCapacity: true)
                    try Task.checkCancellation()
                }
            }
            data.append(contentsOf: chunk)
            return data
        } catch {
            close()
            throw URLSessionTransport.map(error)
        }
    }

    func head(limit: Int) async throws -> Data {
        defer { close() }
        var data = Data()
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count == limit { break }
            }
            return data
        } catch {
            throw URLSessionTransport.map(error)
        }
    }

    func close() {
        bytes.task.cancel()
    }

    private static let chunkSize = 16 * 1024
}
