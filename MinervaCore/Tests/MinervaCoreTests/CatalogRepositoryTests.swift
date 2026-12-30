import XCTest
@testable import MinervaCore

/// Port of the Android `CatalogRepositoryTest`. Java's executor/thread assertions become Task semantics:
/// a superseded or cancelled Task never yields a result, and its in-flight request is closed.
final class CatalogRepositoryTests: XCTestCase {
    private static let emptyAtom = "<feed xmlns='http://www.w3.org/2005/Atom'/>"
    private static let emptyJson = "{\"results\":[]}"
    private static let emptyCrossref = "{\"message\":{\"items\":[]}}"

    private struct Overflow: Error {}

    func testUnexpectedParserFailureEndsLoadingWithAnError() async throws {
        let failing = Counter()
        let repo = CatalogRepository(transport: FakeTransport { _ in
            if failing.next() < 4 { throw Overflow() }
            return Reply(200, CatalogRepositoryTests.emptyJson)
        })
        let message = await searchError(repo, .books, "malformed metadata")
        XCTAssertTrue(message?.contains("unreadable") == true, String(describing: message))
        // The repository stays usable after an unexpected failure.
        let works = try await repo.search(.books, "next")
        XCTAssertEqual([], works)
    }

    func testPaperMissesFallBackFromSciHubToArxivThenSemanticScholar() async throws {
        let transport = FakeTransport { request in
            switch request.url.host {
            case "sci.bban.top": return Reply(404, "Not found")
            case "api.crossref.org": return Reply(200, CatalogRepositoryTests.emptyCrossref)
            case "export.arxiv.org": return Reply(200, CatalogRepositoryTests.emptyAtom)
            default: return Reply(200, "{\"openAccessPdf\":null}")
            }
        }
        let repo = CatalogRepository(transport: transport)
        let message = await searchError(repo, .papers, "\u{00a0} doi:10.1234/a+b  ")
        XCTAssertEqual(CatalogRepository.noOpenPdf, message)
        XCTAssertEqual([try CatalogUrls.sciHubPdf("10.1234/a+b").string, CatalogUrls.papers("doi:10.1234/a+b", "10.1234/a+b").string,
                        try CatalogUrls.semanticScholar("10.1234/a+b").string], transport.urls)
        let terms = try await repo.search(.papers, "  quantum AI  ")
        XCTAssertEqual([], terms)
        XCTAssertEqual([CatalogUrls.crossrefSearch("quantum AI").string, CatalogUrls.papers("quantum AI", nil).string],
                       Array(transport.urls.dropFirst(3)))
    }

    func testUnreachableCrossrefStillSearchesArxiv() async throws {
        let transport = FakeTransport { request in
            if request.url.host == "api.crossref.org" { throw TransportError.unreachable("offline") }
            return Reply(200, CatalogRepositoryTests.emptyAtom)
        }
        let repo = CatalogRepository(transport: transport)
        let works = try await repo.search(.papers, "graphene")
        XCTAssertEqual([], works)
        XCTAssertEqual([CatalogUrls.crossrefSearch("graphene").string, CatalogUrls.papers("graphene", nil).string], transport.urls)
    }

    func testSciHubPdfWithCrossrefMetadataShortCircuitsArxiv() async throws {
        let doiMetadata = "{\"message\":{\"title\":[\"A <i>study</i>\"],\"author\":[{\"given\":\"Ada\",\"family\":\"Lovelace\"}],"
            + "\"issued\":{\"date-parts\":[[2020,1]]}}}"
        let search = "{\"message\":{\"items\":[{\"DOI\":\"10.1/missing\",\"title\":[\"Missing\"]},"
            + "{\"DOI\":\"10.1/found\",\"title\":[\"Found\"]}]}}"
        let transport = FakeTransport { request in
            let url = request.url
            if url.host == "sci.bban.top" { return url.path.contains("missing") ? Reply(404) : Reply.pdf() }
            if url.host == "api.crossref.org" { return Reply(200, url.query == nil ? doiMetadata : search) }
            XCTFail("unexpected request \(url)")
            throw TransportError.unreachable("unexpected")
        }
        let repo = CatalogRepository(transport: transport)
        let doi = try await repo.search(.papers, "https://doi.org/10.1234/xyz.")
        XCTAssertEqual([try CatalogUrls.sciHubPdf("10.1234/xyz").string, try CatalogUrls.crossrefDoi("10.1234/xyz").string], transport.urls)
        let paper = try XCTUnwrap(doi.first)
        XCTAssertEqual("A study", paper.title)
        XCTAssertEqual("Ada Lovelace", paper.creator)
        XCTAssertEqual("Sci-Hub · 2020", paper.detail)
        XCTAssertEqual(try CatalogUrls.sciHubPdf("10.1234/xyz").string, paper.downloadUrl)

        transport.clear()
        let terms = try await repo.search(.papers, "found it")
        XCTAssertEqual([CatalogUrls.crossrefSearch("found it").string, try CatalogUrls.sciHubPdf("10.1/missing").string,
                        try CatalogUrls.sciHubPdf("10.1/found").string], transport.urls)
        XCTAssertEqual(1, terms.count)
        XCTAssertEqual("10.1/found", terms.first?.id)
    }

    func testSciHubPdfSurvivesMissingCrossrefMetadata() async throws {
        let repo = CatalogRepository(transport: FakeTransport { request in
            request.url.host == "sci.bban.top" ? Reply.pdf() : Reply(404)
        })
        let works = try await repo.search(.papers, "10.1234/abc")
        let paper = try XCTUnwrap(works.first)
        XCTAssertEqual("10.1234/abc", paper.title)
        XCTAssertEqual("Sci-Hub", paper.detail)
        XCTAssertEqual("pdf", paper.fileExtension)
    }

    func testLibgenRowShortCircuitsGutenberg() async throws {
        let md5 = "0123456789abcdef0123456789abcdef"
        let page = Libgen.page(Libgen.row("<a href=\"edition.php?id=1\">Dune</a>", "Frank Herbert", "1965", "epub", Libgen.mirrors(md5)))
        let transport = FakeTransport { request in
            switch request.url.host {
            case "libgen.li": return Reply(503)
            case "libgen.bz": return Reply(200, page)
            default:
                XCTFail("unexpected request \(request.url)")
                throw TransportError.unreachable("unexpected")
            }
        }
        let works = try await CatalogRepository(transport: transport).search(.books, "dune")
        XCTAssertEqual([CatalogUrls.libgenSearch("https://libgen.li", "dune").string,
                        CatalogUrls.libgenSearch("https://libgen.bz", "dune").string], transport.urls)
        XCTAssertEqual(1, works.count)
        XCTAssertEqual("Dune", works.first?.title)
        XCTAssertEqual("https://libgen.bz/get.php?md5=" + md5, works.first?.downloadUrl)
    }

    func testServerErrorsAndUntrustedRedirectsNeverTriggerDoiFallback() async throws {
        let arxiv = Counter()
        let transport = FakeTransport { request in
            if request.url.host == "sci.bban.top" { return Reply(404) }
            let reply = Reply(arxiv.next() == 0 ? 503 : 302)
            reply.location = "https://api.semanticscholar.org/not-an-approved-arxiv-redirect"
            return reply
        }
        let repo = CatalogRepository(transport: transport)
        let unavailable = await searchError(repo, .papers, "10.1234/test")
        XCTAssertTrue(unavailable?.contains("503") == true, String(describing: unavailable))
        let unsafe = await searchError(repo, .papers, "10.1234/test")
        XCTAssertTrue(unsafe?.contains("redirect") == true, String(describing: unsafe))
        XCTAssertEqual(2, arxiv.value)
        XCTAssertEqual(4, transport.requests.count)
    }

    func testBoundedTransportRejectsOversizeEvenWithoutContentLength() async throws {
        let transport = FakeTransport { _ in StreamingReply() }
        let message = await searchError(CatalogRepository(transport: transport), .books, "foo")
        XCTAssertTrue(message?.contains("too large") == true, String(describing: message))
        XCTAssertEqual([CatalogUrls.libgenSearch("https://libgen.li", "foo").string, CatalogUrls.libgenSearch("https://libgen.bz", "foo").string,
                        CatalogUrls.libgenSearch("https://libgen.vg", "foo").string, CatalogUrls.books("foo").string], transport.urls)
    }

    func testDeclaredOversizeIsRejectedBeforeReading() async throws {
        let transport = FakeTransport { _ in
            let reply = Reply(200, CatalogRepositoryTests.emptyJson)
            reply.expectedContentLength = Int64(CatalogRepository.responseLimit) + 1
            return reply
        }
        let message = await searchError(CatalogRepository(transport: transport), .books, "foo")
        XCTAssertEqual(CatalogRepository.tooLarge, message)
    }

    func testExpectedNoticesAreNotRetryableWhileFailuresStayRetryable() async throws {
        let transport = FakeTransport { request in
            switch request.url.host {
            case "sci.bban.top": return Reply(404)
            case "export.arxiv.org": return Reply(200, CatalogRepositoryTests.emptyAtom)
            default: return Reply(200, "{\"openAccessPdf\":null}")
            }
        }
        let repo = CatalogRepository(transport: transport)
        do {
            _ = try await repo.search(.books, String(repeating: "a", count: 513))
            XCTFail("Expected a query-length notice")
        } catch let notice as SearchError {
            XCTAssertEqual("Use a search term of 512 characters or fewer.", notice.message)
            XCTAssertEqual(.queryTooLong, notice.notice)
            XCTAssertFalse(notice.retryable)
        }
        do {
            _ = try await repo.search(.papers, "10.1234/a+b")
            XCTFail("Expected a no-open-access-PDF notice")
        } catch let notice as SearchError {
            XCTAssertEqual(CatalogRepository.noOpenPdf, notice.message)
            XCTAssertEqual(.noOpenPdf, notice.notice)
            XCTAssertFalse(notice.retryable)
        }

        let timeout = CatalogRepository(transport: FakeTransport { _ in throw TransportError.timedOut })
        do {
            _ = try await timeout.search(.books, "dune")
            XCTFail("Expected a timeout failure")
        } catch let failure as SearchError {
            XCTAssertTrue(failure.retryable)
            XCTAssertNil(failure.notice)
        }
    }

    func testNoSilentTruncationOrEmptySearch() async throws {
        let transport = FakeTransport { _ in Reply(200, CatalogRepositoryTests.emptyJson) }
        let repo = CatalogRepository(transport: transport)
        let surrogatePairs = String(repeating: "𠜎", count: 513)
        for query in ["   ", String(repeating: "a", count: 513), surrogatePairs] {
            let message = await searchError(repo, .books, query)
            XCTAssertNotNil(message)
        }
        XCTAssertEqual(0, transport.requests.count)
        XCTAssertEqual(String(repeating: "𠜎", count: 512), try CatalogRepository.queryText(String(repeating: "𠜎", count: 512)))
    }

    func testCancellationInterruptsActiveSearchAndNeverDeliversItsResult() async throws {
        let reading = Gate(), interrupted = Gate()
        let requests = Counter()
        let transport = FakeTransport { _ in
            if requests.next() > 0 { return Reply(200, CatalogRepositoryTests.emptyJson) }
            // Blocks like a socket waiting for headers until the Task is cancelled.
            reading.open()
            while !Task.isCancelled { try? await Task.sleep(nanoseconds: 1_000_000) }
            interrupted.open()
            throw CancellationError()
        }
        let repo = CatalogRepository(transport: transport)
        let stale = Task { try await repo.search(.books, "old") }
        await reading.wait()
        stale.cancel()
        let fresh = try await repo.search(.books, "new")
        XCTAssertEqual([], fresh)
        await interrupted.wait()
        await assertThrowsError(try await stale.value) { XCTAssertTrue($0 is CancellationError, "\($0)") }
    }

    func testCancelledReadClosesTheActiveResponse() async throws {
        let reply = BlockingReply()
        let repo = CatalogRepository(transport: FakeTransport { _ in reply })
        let search = Task { try await repo.search(.books, "old") }
        await reply.reading.wait()
        search.cancel()
        await assertThrowsError(try await search.value) { XCTAssertTrue($0 is CancellationError, "\($0)") }
        XCTAssertTrue(reply.closed)
    }

    func testSupersededSearchNeverYieldsALateResult() async throws {
        let md5 = "0123456789abcdef0123456789abcdef"
        let page = Libgen.page(Libgen.row("<a href=\"edition.php?id=1\">Dune</a>", "Frank Herbert", "1965", "epub", Libgen.mirrors(md5)))
        let release = Gate(), reached = Gate()
        let replies = Counter()
        let late = Reply(200, page)
        // The transport ignores cancellation and answers with a full page after the search was superseded.
        let transport = FakeTransport { _ in
            if replies.next() == 0 {
                reached.open()
                await release.wait()
                return late
            }
            return Reply(200, page)
        }
        let repo = CatalogRepository(transport: transport)
        let stale = Task { try await repo.search(.books, "old") }
        await reached.wait()
        stale.cancel()
        let fresh = try await repo.search(.books, "new")
        XCTAssertEqual(1, fresh.count)
        release.open()
        await assertThrowsError(try await stale.value) { XCTAssertTrue($0 is CancellationError, "\($0)") }
        XCTAssertTrue(late.closed)
    }

    func testSearchCancelledBeforeItStartsMakesNoRequest() async throws {
        let transport = FakeTransport { _ in Reply(200, CatalogRepositoryTests.emptyJson) }
        let repo = CatalogRepository(transport: transport)
        let start = Gate()
        let queued = Task {
            await start.wait()
            return try await repo.search(.books, "old")
        }
        queued.cancel()
        start.open()
        await assertThrowsError(try await queued.value) { XCTAssertTrue($0 is CancellationError, "\($0)") }
        let fresh = try await repo.search(.books, "new")
        XCTAssertEqual([], fresh)
        XCTAssertEqual(CatalogUrls.libgenSearch("https://libgen.li", "new").string, transport.urls.first)
    }

    func testRequestsCarryPerSourceHeadersAndTimeouts() async throws {
        let transport = FakeTransport { request in
            switch request.url.host {
            case "sci.bban.top": return Reply.pdf()
            default: return Reply(200, "{\"message\":{}}")
            }
        }
        _ = try await CatalogRepository(transport: transport).search(.papers, "10.1234/abc")
        let probe = transport.requests[0], crossref = transport.requests[1]
        XCTAssertEqual(["Accept": "application/pdf", "User-Agent": CatalogRepository.browserAgent], probe.headers)
        XCTAssertEqual(12, probe.timeout)
        XCTAssertEqual(["Accept": "application/json", "User-Agent": CatalogRepository.appAgent], crossref.headers)
        XCTAssertEqual(20, crossref.timeout)
        XCTAssertEqual("Mozilla/5.0 (Linux; Android 14; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Mobile Safari/537.36",
                       CatalogRepository.browserAgent)
    }
}

/// A body that never ends: the transport's byte cap trips, as Java's LimitedInput did.
private final class StreamingReply: HTTPResponse, @unchecked Sendable {
    let status = 200
    let contentType: String? = "text/html"
    let expectedContentLength: Int64 = -1
    func header(_ name: String) -> String? { nil }
    func body(limit: Int) async throws -> Data {
        var data = Data()
        let chunk = Data(repeating: UInt8(ascii: " "), count: 64 * 1024)
        while true {
            data.append(chunk)
            if data.count > limit { throw CatalogLimitError.tooLarge }
        }
    }
    func close() {}
}

/// A response whose body read blocks until the response is closed.
private final class BlockingReply: HTTPResponse, @unchecked Sendable {
    let status = 200
    let contentType: String? = "text/html"
    let expectedContentLength: Int64 = -1
    let reading = Gate()
    private let closedGate = Gate()
    var closed: Bool { closedGate.isOpen }
    func header(_ name: String) -> String? { nil }
    func body(limit: Int) async throws -> Data {
        reading.open()
        await closedGate.wait()
        throw TransportError.unreachable("connection closed")
    }
    func close() { closedGate.open() }
}
