import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import MinervaCore

/// Per-mirror failures survive the LibGen → Gutenberg fallback, and download failures keep their reason.
final class FailureReportingTests: XCTestCase {
    private static let md5 = "0123456789abcdef0123456789abcdef"

    private func mirrorFailures(_ category: MinervaCore.Category, _ query: String, _ repo: CatalogRepository) async -> SearchError? {
        do {
            let works = try await repo.search(category, query)
            XCTFail("Expected a SearchError, got \(works.count) works")
        } catch let error as SearchError {
            return error
        } catch {
            XCTFail("Expected a SearchError, got \(error)")
        }
        return nil
    }

    func testEveryMirrorFailureReachesTheFinalErrorInMirrorOrder() async throws {
        let transport = FakeTransport { request in
            switch request.url.host {
            case "libgen.li": throw TransportError.timedOut
            case "libgen.bz": return Reply(403, "Forbidden")
            case "libgen.vg": throw TransportError.unreachable("refused")
            default: throw TransportError.unreachable("offline")
            }
        }
        let error = await mirrorFailures(.books, "dune", CatalogRepository(transport: transport))
        // Android's message for the Gutenberg failure is unchanged; the mirror diagnosis rides beside it.
        XCTAssertEqual(CatalogRepository.unreachable, error?.message)
        XCTAssertEqual([MirrorFailure(host: "libgen.li", reason: .timedOut),
                        MirrorFailure(host: "libgen.bz", reason: .status(403)),
                        MirrorFailure(host: "libgen.vg", reason: .unreachable)], error?.mirrorFailures)
        XCTAssertEqual("libgen.li timed out; libgen.bz answered HTTP 403; libgen.vg could not be reached",
                       MirrorFailure.list(error?.mirrorFailures ?? []))
        // Same order and fallback as the APK: three mirrors, then Gutenberg.
        XCTAssertEqual(["libgen.li", "libgen.bz", "libgen.vg", "gutendex.com"], transport.requests.map { $0.url.host })
    }

    func testBlockedMirrorsWithAnEmptyFallbackAreNotNothingFound() async throws {
        let transport = FakeTransport { request in
            if request.url.host?.hasPrefix("libgen.") == true { return Reply(451) }
            return Reply(200, "{\"results\":[]}")
        }
        let error = await mirrorFailures(.books, "dune", CatalogRepository(transport: transport))
        XCTAssertEqual(CatalogRepository.libgenDown, error?.message)
        XCTAssertEqual([451, 451, 451], error?.mirrorFailures.compactMap {
            if case .status(let status) = $0.reason { return status } else { return nil }
        })
    }

    func testOneAnsweringMirrorKeepsAnEmptySearchEmpty() async throws {
        let transport = FakeTransport { request in
            switch request.url.host {
            case "libgen.li": throw TransportError.timedOut
            case "libgen.bz", "libgen.vg": return Reply(200, Libgen.page())
            default: return Reply(200, "{\"results\":[]}")
            }
        }
        let works = try await CatalogRepository(transport: transport).search(.books, "dune")
        XCTAssertEqual([], works)
    }

    func testFallbackSuccessDropsMirrorFailures() async throws {
        let gutenberg = "{\"results\":[{\"id\":7,\"copyright\":false,\"title\":\"Dune\",\"authors\":[],\"formats\":"
            + "{\"application/epub+zip\":\"https://www.gutenberg.org/ebooks/7.epub3.images\"}}]}"
        let transport = FakeTransport { request in
            request.url.host?.hasPrefix("libgen.") == true ? Reply(503) : Reply(200, gutenberg)
        }
        let works = try await CatalogRepository(transport: transport).search(.books, "dune")
        XCTAssertEqual(1, works.count)
    }

    func testTooManyRequestsKeepsItsOwnMessage() async throws {
        let transport = FakeTransport { _ in Reply(429) }
        let error = await mirrorFailures(.books, "dune", CatalogRepository(transport: transport))
        XCTAssertEqual("The catalog is receiving too many requests. Try again later.", error?.message)
        XCTAssertEqual(MirrorFailure(host: "libgen.li", reason: .status(429)), error?.mirrorFailures.first)
    }

    func testResolverReportsEachMirrorsLastFailure() async throws {
        let transport = FakeTransport { request in
            switch request.url.host {
            case "libgen.bz": return Reply(403)
            case "libgen.li": throw TransportError.timedOut
            default: return Reply(200, "<html>no key</html>")
            }
        }
        await assertThrowsError(try await LibgenResolver(transport: transport)
            .resolve("https://libgen.bz/get.php?md5=" + FailureReportingTests.md5)) {
            XCTAssertEqual(DownloadFailure.unavailable([
                MirrorFailure(host: "libgen.bz", reason: .status(403)),
                MirrorFailure(host: "libgen.li", reason: .timedOut),
                MirrorFailure(host: "libgen.vg", reason: .noFile),
            ]), $0 as? DownloadFailure)
            XCTAssertEqual("LibGen didn’t hand over the file (libgen.bz answered HTTP 403; libgen.li timed out; "
                + "libgen.vg offered no file). Try again, try another network, or choose another result.",
                ($0 as? DownloadFailure)?.message)
        }
    }

    func testDeliveredBodiesAreJudgedByStatusAndType() {
        XCTAssertNil(DownloadFailure(status: 200, mimeType: "application/pdf"))
        XCTAssertNil(DownloadFailure(status: 206, mimeType: nil))
        XCTAssertEqual(.status(404), DownloadFailure(status: 404, mimeType: "text/html"))
        XCTAssertEqual(.webPage, DownloadFailure(status: 200, mimeType: "TEXT/HTML"))
        XCTAssertEqual(.other, DownloadFailure(status: nil, mimeType: nil))
    }

    func testTransferErrorsKeepTheirReason() {
        XCTAssertEqual(.timedOut, DownloadFailure(transferError: URLError(.timedOut)))
        XCTAssertEqual(.connection, DownloadFailure(transferError: URLError(.networkConnectionLost)))
        XCTAssertEqual(.connection, DownloadFailure(transferError: URLError(.notConnectedToInternet)))
        XCTAssertEqual(.storage, DownloadFailure(transferError: URLError(.cannotWriteToFile)))
        XCTAssertEqual(.other, DownloadFailure(transferError: URLError(.badServerResponse)))
        XCTAssertEqual(.other, DownloadFailure(transferError: CocoaError(.fileWriteUnknown)))
        let messages = Set([DownloadFailure.timedOut, .connection, .storage, .status(500), .webPage, .invalidLink, .other]
            .map(\.message))
        XCTAssertEqual(7, messages.count, "every reason has its own advice")
    }
}
