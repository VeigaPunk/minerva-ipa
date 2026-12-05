import XCTest
@testable import MinervaCore

/// Edge cases where the port must classify exactly like java.net.URI and Android's org.json.
/// URI expectations were produced by running the Android CatalogUrls sources on OpenJDK 21.
final class JavaParityTests: XCTestCase {
    func testUriParsingMatchesJava() throws {
        let md5 = "0123456789abcdef0123456789abcdef"
        // An unparseable port or a non-hostname falls back to a registry authority without a host.
        XCTAssertNil(try JavaURI("https://libgen.li:99999999999/get.php?md5=" + md5).host)
        XCTAssertNil(try JavaURI("https://a_b.libgen.li/x").host)
        XCTAssertNil(try JavaURI("https://a@b@c/x").host)
        XCTAssertNil(try JavaURI("https://1.2.3.4.5/x").host)
        XCTAssertEqual("1.2.3.4", try JavaURI("https://1.2.3.4/x").host)
        XCTAssertEqual("[::1]", try JavaURI("https://[::1]/x.pdf").host)
        XCTAssertEqual(-1, try JavaURI("https://libgen.li:/get.php").port)
        XCTAssertTrue(CatalogUrls.isLibgenDownload("https://LIBGEN.LI:443/get.php?md5=" + md5 + "&key=x"))
        XCTAssertTrue(CatalogUrls.isLibgenDownload("https://libgen.li/get.php?x=1&&md5=" + md5 + "&"))
        XCTAssertFalse(CatalogUrls.isLibgenDownload("https://libgen.li./get.php?md5=" + md5))
        XCTAssertTrue(CatalogUrls.isDownloadUrl("https://example.com:65535/x", "pdf"))
        XCTAssertFalse(CatalogUrls.isDownloadUrl("https://example.com:65536/x", "pdf"))
        XCTAssertFalse(CatalogUrls.isDownloadUrl("https://example.com:0/x", "pdf"))
        XCTAssertTrue(CatalogUrls.isDownloadUrl("https://[::1]/x.pdf", "pdf"))
        for invalid in ["not a url", "https://ex ample.com/x", "https://example.com/[x]", "https://example.com/x#a#b",
                        "https://host%zz.com/x", "https://", "1abc:x", "https://example.com/\u{00a0}"] {
            XCTAssertThrowsError(try JavaURI(invalid), invalid)
        }
        XCTAssertEqual("https://example.com/%C3%A9/%C3%BC?q=%C3%B1#%C3%A7", try JavaURI("https://example.com/é/ü?q=ñ#ç").toASCIIString())
        XCTAssertEqual("https://example.com/%C3%A9", try JavaURI("https://example.com/e\u{301}").toASCIIString())
    }

    func testRedirectResolutionMatchesJava() throws {
        let base = try JavaURI("https://libgen.li/get.php?md5=x")
        XCTAssertEqual("https://libgen.li/../x?y", try base.resolve("../x?y").string)
        XCTAssertEqual("https://libgen.bz/a", try base.resolve("//libgen.bz/a").string)
        XCTAssertEqual("https://libgen.li/a/./b/../c", try base.resolve("/a/./b/../c").string)
        XCTAssertEqual("https://libgen.li/get.php?md5=x#f", try base.resolve("#f").string)
        XCTAssertEqual("https://libgen.li/?q", try base.resolve("?q").string)
        XCTAssertEqual("https://libgen.li/", try base.resolve("").string)
        XCTAssertEqual("https://libgen.li/g;x", try base.resolve("g;x").string)
        XCTAssertEqual("http://www.gutenberg.org/x?y", try JavaURI("http://www.gutenberg.org/ebooks/7.epub3.images").resolve("../x?y").string)
        XCTAssertEqual("http://arxiv.org/g;x", try JavaURI("http://arxiv.org").resolve("g;x").string)
        XCTAssertEqual("file:/sdcard/g;x", try JavaURI("file:///sdcard/a").resolve("g;x").string)
        XCTAssertThrowsError(try base.resolve("a b"))
    }

    func testCatalogDownloadUpgradesOnlyKnownHosts() {
        XCTAssertEqual("https://www.gutenberg.org/ebooks/7.epub", CatalogUrls.catalogDownload("http://www.gutenberg.org/ebooks/7.epub#frag", .gutenberg))
        XCTAssertEqual("https://www.gutenberg.org/ebooks/7.epub", CatalogUrls.catalogDownload("HTTP://www.gutenberg.org/ebooks/7.epub", .gutenberg))
        XCTAssertEqual("https://arxiv.org/", CatalogUrls.catalogDownload("http://arxiv.org/", .arxiv))
        XCTAssertNil(CatalogUrls.catalogDownload("http://arxiv.org", .arxiv))
        XCTAssertNil(CatalogUrls.catalogDownload("mailto:someone@example.com", .arxiv))
    }

    func testDoiAndArxivRecognitionMatchesJava() {
        XCTAssertNil(CatalogUrls.doi("10.123/abc"))
        XCTAssertNil(CatalogUrls.doi("10.1234567890/abc"))
        XCTAssertEqual("10.48550/arxiv", CatalogUrls.doi("10.48550/arxiv."))
        XCTAssertEqual("10.1234/x", CatalogUrls.doi("doı:10.1234/x"))  // dotless i folds to "i" in regionMatches
        XCTAssertEqual("10.1234/x", CatalogUrls.doi("DOİ:10.1234/x"))
        XCTAssertNil(CatalogUrls.doi("dоi:10.1234/x"))  // Cyrillic o
        XCTAssertEqual("id_list=hep-th%2F9901001v10&max_results=1", CatalogUrls.papers("arxiv:hep-th/9901001v10", nil).rawQuery)
        XCTAssertEqual("id_list=Hep.Th-x%2F9901001V2&max_results=1", CatalogUrls.papers("Hep.Th-x/9901001V2", nil).rawQuery)
        XCTAssertEqual("search_query=all%3A2301.00456v0&start=0&max_results=20", CatalogUrls.papers("2301.00456v0", nil).rawQuery)
        XCTAssertEqual("search_query=all%3A2301.004567&start=0&max_results=20", CatalogUrls.papers("2301.004567", nil).rawQuery)
        XCTAssertEqual("id_list=1706.03762&max_results=1", CatalogUrls.papers("https://arxiv.org/abs/1706.03762", nil).rawQuery)
    }

    func testOrgJsonTypingRules() throws {
        // Numeric strings count for optLong/optInt; only a real JSON false marks a public-domain book.
        let book = "{\"id\":\"7\",\"copyright\":false,\"title\":\"T\",\"formats\":{\"application/epub+zip\":\"https://www.gutenberg.org/7.epub\"}}"
        XCTAssertEqual(["7"], try CatalogJson.books(utf8("{\"results\":[" + book + "]}")).map(\.id))
        XCTAssertEqual([], try CatalogJson.books(utf8("{\"results\":[" + book.replacingOccurrences(of: "false", with: "\"false\"") + "]}")))
        XCTAssertEqual([], try CatalogJson.books(utf8("{\"results\":[" + book.replacingOccurrences(of: "false", with: "0") + "]}")))
        // Android's tokener is lenient: comments, single quotes, unquoted names, '=' separators, trailing input.
        let lenient = "/* c */ {results: [ {'id': 7.9, copyright = FALSE, # note\n title: 'T', formats: {'application/epub+zip': 'https://www.gutenberg.org/7.epub'}} ]} trailing"
        XCTAssertEqual(["7"], try CatalogJson.books(utf8(lenient)).map(\.id))
        // A title that is not a string is no title; a long year wraps like Long.intValue().
        let paper = "{\"paperId\":\"p\",\"title\":\"T\",\"year\":4294969296,\"openAccessPdf\":{\"url\":\"https://x.example/a.pdf\"}}"
        XCTAssertEqual("2000", try CatalogJson.semanticScholar(utf8(paper)).first?.detail)
        XCTAssertThrowsError(try CatalogJson.semanticScholar(utf8(paper.replacingOccurrences(of: "\"T\"", with: "7"))))
        for malformed in ["", "[]", "{", "{\"a\":}", "{\"a\" 1}", "{\"a\":NaN}", "{\"a\":\"\\u12\"}", String(repeating: "[", count: 600)] {
            XCTAssertThrowsError(try JSONObject(parsing: malformed), malformed) { XCTAssertTrue($0 is MalformedResponse) }
        }
        XCTAssertEqual("null", try JSONObject(parsing: "{\"a\":null}").optString("a", "x"))
        XCTAssertTrue(try JSONObject(parsing: "{\"a\":null}").isNull("a"))
        XCTAssertEqual(-1, try JSONObject(parsing: "{\"a\":true}").optInt("a", -1))
        XCTAssertEqual(255, try JSONObject(parsing: "{\"a\":0xFF}").optInt("a", -1))
        XCTAssertEqual(8, try JSONObject(parsing: "{\"a\":010}").optInt("a", -1))
    }

    /// Java turns absurd nesting into an unreadable response; here it must neither recurse nor crash a small stack.
    func testDeepNestingIsRejectedWithoutCrashingASmallStack() {
        let finished = expectation(description: "parsed on a 256 KiB stack")
        let thread = Thread {
            let deepest = String(repeating: "[", count: 510) + "{\"a\":1}" + String(repeating: "]", count: 510)
            let parse = { (text: String) -> Bool in (try? JSONObject(parsing: text)) != nil }
            XCTAssertTrue(parse("{\"x\":" + deepest + "}"))
            XCTAssertFalse(parse("{\"x\":[" + deepest + "]}"))
            XCTAssertFalse(parse("{\"x\":" + String(repeating: "[", count: 100_000)))
            finished.fulfill()
        }
        thread.stackSize = 256 * 1024
        thread.start()
        wait(for: [finished], timeout: 20)
    }

    func testUnreadableResponsesBecomeTheUnreadableNotice() async throws {
        let repo = CatalogRepository(transport: FakeTransport { request in
            request.url.host == "gutendex.com" ? Reply(200, "{\"results\":") : Reply(503)
        })
        let message = await searchError(repo, .books, "anything")
        XCTAssertEqual("The catalog returned an unreadable response. Try again later.", message)
        let timeout = CatalogRepository(transport: FakeTransport { _ in throw TransportError.timedOut })
        let timedOut = await searchError(timeout, .books, "anything")
        XCTAssertEqual("The catalog took too long to respond. Try again.", timedOut)
        let offline = CatalogRepository(transport: FakeTransport { _ in throw TransportError.unreachable("offline") })
        let unreachable = await searchError(offline, .books, "anything")
        XCTAssertEqual("Could not reach the catalog. Check your connection and try again.", unreachable)
    }

    func testArxivErrorEntryIsUnreadableNotAMiss() {
        let error = "<feed xmlns='http://www.w3.org/2005/Atom'><entry><id>http://arxiv.org/api/errors#incorrect_id_format</id>"
            + "<title>Error</title></entry></feed>"
        XCTAssertThrowsError(try ArxivFeed.read(utf8(error))) { XCTAssertTrue($0 is MalformedResponse) }
        XCTAssertThrowsError(try ArxivFeed.read(utf8("<?xml version='1.0'?><!-- c --><!DOCTYPE feed><feed xmlns='http://www.w3.org/2005/Atom'/>")))
        XCTAssertThrowsError(try ArxivFeed.read(utf8("<feed xmlns='http://www.w3.org/2005/Atom'><entry><title>a<b/>c</title></entry></feed>")))
        XCTAssertEqual([], try ArxivFeed.read(utf8("<feed xmlns='http://www.w3.org/2005/Atom'><entry><title><![CDATA[A]]> b</title></entry></feed>")))
    }
}
