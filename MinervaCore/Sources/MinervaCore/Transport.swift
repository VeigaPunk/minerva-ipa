import Foundation

/// One GET request. The core sets every header; the transport adds nothing that changes semantics.
public struct HTTPRequest: Sendable {
    public var url: URL
    /// Accept, User-Agent, Range ... set by the core.
    public var headers: [String: String]
    /// Idle/read timeout in seconds (Java `setReadTimeout`).
    public var timeout: TimeInterval

    public init(url: URL, headers: [String: String], timeout: TimeInterval) {
        self.url = url
        self.headers = headers
        self.timeout = timeout
    }
}

public protocol HTTPResponse: AnyObject, Sendable {
    var status: Int { get }
    /// Raw Content-Type header value.
    var contentType: String? { get }
    /// -1 when unknown.
    var expectedContentLength: Int64 { get }
    /// Case-insensitive header lookup (used for "Location").
    func header(_ name: String) -> String?
    /// Reads the whole body; throws `CatalogLimitError.tooLarge` as soon as more than `limit` bytes arrive.
    func body(limit: Int) async throws -> Data
    /// The first `limit` bytes of the body, or all of it when it is shorter; the rest is not downloaded.
    func head(limit: Int) async throws -> Data
    /// Cancels/disconnects; idempotent.
    func close()
}

extension HTTPResponse {
    public func head(limit: Int) async throws -> Data {
        try await body(limit: CatalogRepository.responseLimit).prefix(limit)
    }
}

public protocol HTTPTransport: Sendable {
    /// GET; MUST NOT follow redirects (3xx returned as-is with Location). Returns once headers arrive.
    /// Throws TransportError.timedOut on timeout, CancellationError when the Task is cancelled,
    /// TransportError.unreachable for any other network failure.
    func open(_ request: HTTPRequest) async throws -> HTTPResponse
}

public enum TransportError: Error, Equatable {
    case timedOut
    case unreachable(String)
}

public enum CatalogLimitError: Error {
    case tooLarge
}

/// User-facing search failure (Java `CatalogRepository.Notice`). `message` keeps the Android wording;
/// `mirrorFailures` says, in mirror order, why each LibGen mirror was skipped before the fallback failed.
public struct SearchError: Error, Equatable {
    /// Expected outcomes that explain themselves without a retry, alongside the default failure kind.
    public enum Notice: Equatable {
        case queryTooLong
        case noOpenPdf
    }

    public let message: String
    public let mirrorFailures: [MirrorFailure]
    public let notice: Notice?
    public let retryable: Bool

    public init(message: String, mirrorFailures: [MirrorFailure] = [], notice: Notice? = nil, retryable: Bool = true) {
        self.message = message
        self.mirrorFailures = mirrorFailures
        self.notice = notice
        self.retryable = retryable
    }
}

/// A provider returned bytes the parsers cannot read (Java JSONException / XmlPullParserException).
struct MalformedResponse: Error {
    let reason: String
    init(_ reason: String) { self.reason = reason }
}

extension HTTPTransport {
    /// Opens a Java-style URI; a URI Foundation cannot represent is a network failure, like a refused connection.
    func open(_ uri: JavaURI, headers: [String: String], timeout: TimeInterval) async throws -> HTTPResponse {
        guard let url = URL(string: uri.toASCIIString()) else {
            throw TransportError.unreachable("Unsupported URL")
        }
        return try await open(HTTPRequest(url: url, headers: headers, timeout: timeout))
    }
}
