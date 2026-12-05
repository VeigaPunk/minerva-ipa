import XCTest
@testable import MinervaCore

/// Port of the Android `LibgenResolverTest`.
final class LibgenResolverTests: XCTestCase {
    private static let md5 = "0123456789abcdef0123456789abcdef"
    private static let keyedPage = "<html><a href=\"get.php?md5=" + md5 + "&amp;key=K3Y9\"><h2>GET</h2></a></html>"
    private static let cdn = "https://cdn3.booksdl.lc/get.php?md5=" + md5 + "&key=K3Y9&file=book.epub"

    private static func file() -> Reply {
        let reply = Reply(206, "x")
        reply.contentType = "application/octet-stream"
        return reply
    }

    func testKeyedGetRedirectsToTheCdnFile() async throws {
        let transport = FakeTransport { request in
            if request.url.path == "/ads.php" { return Reply(200, LibgenResolverTests.keyedPage) }
            if request.url.host == "libgen.li" { return Reply.redirect(LibgenResolverTests.cdn) }
            return LibgenResolverTests.file()
        }
        let resolved = try await LibgenResolver(transport: transport).resolve("https://libgen.li/get.php?md5=" + LibgenResolverTests.md5)
        XCTAssertEqual(LibgenResolverTests.cdn, resolved)
        XCTAssertEqual(["https://libgen.li/ads.php?md5=" + LibgenResolverTests.md5,
                        "https://libgen.li/get.php?md5=" + LibgenResolverTests.md5 + "&key=K3Y9", LibgenResolverTests.cdn], transport.urls)
        let agent = "AndroidDownloadManager/14 (Linux; U; Android 14; Pixel 7 Build/AP1A)"
        XCTAssertEqual(["User-Agent": agent, "Accept": "text/html"], transport.requests[0].headers)
        XCTAssertEqual(["User-Agent": agent, "Range": "bytes=0-0"], transport.requests[1].headers)
        XCTAssertEqual(20, transport.requests[1].timeout)
    }

    func testAdsPagesWithoutAKeyFailAfterEveryMirror() async throws {
        let transport = FakeTransport { request in
            XCTAssertEqual("/ads.php", request.url.path)
            return Reply(200, "<html>No key here: get.php?md5=" + LibgenResolverTests.md5 + "</html>")
        }
        await assertThrowsError(try await LibgenResolver(transport: transport).resolve("https://libgen.bz/get.php?md5=" + LibgenResolverTests.md5)) {
            XCTAssertEqual(DownloadFailure.unavailable(["libgen.bz", "libgen.li", "libgen.vg"].map {
                MirrorFailure(host: $0, reason: .noFile)
            }), $0 as? DownloadFailure)
        }
        XCTAssertEqual(["libgen.bz", "libgen.bz", "libgen.li", "libgen.li", "libgen.vg", "libgen.vg"], transport.requests.map { $0.url.host })
    }

    func testTransientKeyedFailureIsRetried() async throws {
        let keyed = Counter()
        let transport = FakeTransport { request in
            if request.url.path == "/ads.php" { return Reply(200, LibgenResolverTests.keyedPage) }
            if request.url.host == "libgen.li" {
                return keyed.next() == 0 ? Reply(503) : Reply.redirect(LibgenResolverTests.cdn)
            }
            return LibgenResolverTests.file()
        }
        let resolved = try await LibgenResolver(transport: transport).resolve("https://libgen.li/get.php?md5=" + LibgenResolverTests.md5)
        XCTAssertEqual(LibgenResolverTests.cdn, resolved)
        XCTAssertEqual(2, keyed.value)
    }

    func testHtmlAndUntrustedRedirectsAreNotFiles() async throws {
        let transport = FakeTransport { request in
            if request.url.path == "/ads.php" { return Reply(200, LibgenResolverTests.keyedPage) }
            if request.url.host == "libgen.li" { return Reply.redirect("https://cdn.example.org/book.epub") }
            let page = Reply(200, "<html/>")
            page.contentType = "text/html; charset=utf-8"
            return page
        }
        await assertThrowsError(try await LibgenResolver(transport: transport).resolve("https://libgen.li/get.php?md5=" + LibgenResolverTests.md5))
    }

    func testOtherUrlsPassThroughUntouched() async throws {
        let transport = FakeTransport { request in
            XCTFail("unexpected request \(request.url)")
            throw TransportError.unreachable("unexpected")
        }
        let gutenberg = "https://www.gutenberg.org/ebooks/7.epub3.images"
        let resolved = try await LibgenResolver(transport: transport).resolve(gutenberg)
        XCTAssertEqual(gutenberg, resolved)
        XCTAssertEqual(0, transport.requests.count)
    }

    func testCancelledResolveStopsWithoutFurtherRequests() async throws {
        let transport = FakeTransport { _ in
            withUnsafeCurrentTask { $0?.cancel() }
            return Reply(200, "<html>no key</html>")
        }
        await assertThrowsError(try await LibgenResolver(transport: transport).resolve("https://libgen.li/get.php?md5=" + LibgenResolverTests.md5)) {
            XCTAssertTrue($0 is CancellationError, "\($0)")
        }
        XCTAssertEqual(1, transport.requests.count)
    }
}
