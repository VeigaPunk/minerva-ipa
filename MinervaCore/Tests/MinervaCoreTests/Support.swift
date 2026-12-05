import Foundation
import XCTest
@testable import MinervaCore

/// Canned response standing in for the Android tests' HttpURLConnection fakes.
final class Reply: HTTPResponse, @unchecked Sendable {
    let status: Int
    let data: Data
    var location: String?
    var contentType: String? = "text/html"
    var expectedContentLength: Int64 = -1
    private let lock = NSLock()
    private var closeCount = 0

    init(_ status: Int, _ body: String = "") {
        self.status = status
        self.data = Data(body.utf8)
    }

    static func redirect(_ location: String) -> Reply {
        let reply = Reply(302)
        reply.location = location
        return reply
    }

    static func pdf() -> Reply {
        let reply = Reply(200)
        reply.contentType = "application/pdf"
        return reply
    }

    var closed: Bool { lock.synchronized { closeCount > 0 } }

    func header(_ name: String) -> String? {
        name.caseInsensitiveCompare("Location") == .orderedSame ? location : nil
    }

    func body(limit: Int) async throws -> Data {
        if data.count > limit { throw CatalogLimitError.tooLarge }
        return data
    }

    func close() {
        lock.synchronized { closeCount += 1 }
    }
}

/// Records every request and answers through `handler`.
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [HTTPRequest] = []
    private let handler: @Sendable (HTTPRequest) async throws -> HTTPResponse

    init(_ handler: @escaping @Sendable (HTTPRequest) async throws -> HTTPResponse) {
        self.handler = handler
    }

    var requests: [HTTPRequest] { lock.synchronized { recorded } }
    var urls: [String] { requests.map(\.url.absoluteString) }

    func clear() { lock.synchronized { recorded.removeAll() } }

    func open(_ request: HTTPRequest) async throws -> HTTPResponse {
        lock.synchronized { recorded.append(request) }
        return try await handler(request)
    }
}

/// A thread-safe counter/flag box for transport closures.
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    @discardableResult
    func next() -> Int { lock.synchronized { defer { count += 1 }; return count } }

    var value: Int { lock.synchronized { count } }
}

/// A one-shot gate a fake transport can block on until the test opens it.
final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let resume = lock.synchronized { () -> Bool in
                if opened { return true }
                waiters.append(continuation)
                return false
            }
            if resume { continuation.resume() }
        }
    }

    func open() {
        let pending = lock.synchronized { () -> [CheckedContinuation<Void, Never>] in
            opened = true
            defer { waiters.removeAll() }
            return waiters
        }
        pending.forEach { $0.resume() }
    }

    var isOpen: Bool { lock.synchronized { opened } }
}

extension XCTestCase {
    func assertThrowsError<T>(_ expression: @autoclosure () async throws -> T, file: StaticString = #filePath,
                              line: UInt = #line, _ check: (Error) -> Void = { _ in }) async {
        do {
            _ = try await expression()
            XCTFail("Expected an error", file: file, line: line)
        } catch {
            check(error)
        }
    }

    /// The SearchError message of a failed search, or a test failure.
    func searchError(_ repo: CatalogRepository, _ category: MinervaCore.Category, _ query: String,
                     file: StaticString = #filePath, line: UInt = #line) async -> String? {
        do {
            let works = try await repo.search(category, query)
            XCTFail("Expected a SearchError, got \(works.count) works", file: file, line: line)
        } catch let error as SearchError {
            return error.message
        } catch {
            XCTFail("Expected a SearchError, got \(error)", file: file, line: line)
        }
        return nil
    }
}

enum Fixtures {
    static func data(_ name: String) throws -> Data {
        guard let directory = Bundle.module.url(forResource: "Fixtures", withExtension: nil) else {
            throw XCTSkip("Fixtures directory missing from the test bundle")
        }
        return try Data(contentsOf: directory.appendingPathComponent(name))
    }

    static func exists(_ name: String) -> Bool {
        guard let directory = Bundle.module.url(forResource: "Fixtures", withExtension: nil) else { return false }
        return FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path)
    }
}

/// Builders shared with the Android tests (CatalogMetadataTest.libgenRow/libgenPage/libgenMirrors).
enum Libgen {
    static func row(_ titleCell: String, _ author: String, _ year: String, _ fileExtension: String, _ mirrors: String) -> String {
        "<tr><td>" + titleCell + "</td><td>" + author + "</td><td>Publisher</td><td>" + year
            + "</td><td>English</td><td>300</td><td><a href=\"file.php?id=1\">1 MB</a></td><td>" + fileExtension
            + "</td><td>" + mirrors + "</td></tr>"
    }

    static func page(_ rows: String...) -> String {
        "<html><body><table id=\"tablelibgen\"><thead><tr><th>Title</th></tr></thead><tbody>"
            + rows.joined() + "</tbody></table></body></html>"
    }

    static func mirrors(_ md5: String) -> String {
        "<a href=\"/ads.php?md5=" + md5 + "\">[1]</a><a href=\"https://annas-archive.org/md5/" + md5 + "\">[2]</a>"
    }
}

func utf8(_ text: String) -> Data { Data(text.utf8) }

extension NSLock {
    /// `withLock` needs macOS 14 / iOS 17 on Apple platforms; the package supports macOS 13.
    func synchronized<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
