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

    func testDownloadedFileBytesMustMatchTheirExtension() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MinervaDownloadChecks-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        func check(_ body: Data, named name: String) throws -> DownloadFailure? {
            let url = directory.appendingPathComponent(name)
            try body.write(to: url)
            return DownloadFailure(contentsOf: url, filename: name)
        }

        // PDFs use servesPdf's rule: "%PDF-" somewhere within the first 1024 bytes, not past them.
        XCTAssertNil(try check(Data("%PDF-1.7\n".utf8), named: "Paper.pdf"))
        XCTAssertNil(try check(Data("\r\n\u{FEFF}%PDF-1.4".utf8), named: "Paper.PDF"))
        XCTAssertNil(try check(Data((String(repeating: " ", count: 1019) + "%PDF-1.7").utf8), named: "Paper.pdf"))
        XCTAssertEqual(.webPage, try check(Data("<!DOCTYPE html><html>captcha</html>".utf8), named: "Paper.pdf"))
        XCTAssertEqual(.webPage, try check(Data(), named: "Paper.pdf"))
        XCTAssertEqual(.webPage, try check(Data((String(repeating: " ", count: 1020) + "%PDF-1.7").utf8),
                                           named: "Paper.pdf"))

        // EPUBs must start with the local file header PK\x03\x04.
        let zipHead = Data([0x50, 0x4B, 0x03, 0x04, 0x14, 0x00])
        XCTAssertNil(try check(zipHead, named: "Book.epub"))
        XCTAssertNil(try check(zipHead, named: "Book.EPUB"))
        XCTAssertEqual(.webPage, try check(Data("%PDF-1.7".utf8), named: "Book.epub"))
        XCTAssertEqual(.webPage, try check(Data("<html>error</html>".utf8), named: "Book.epub"))
        XCTAssertEqual(.webPage, try check(zipHead, named: "Paper.pdf"))

        // Other extensions keep the status/MIME verdict alone; missing or unreadable files fail as storage.
        XCTAssertNil(try check(Data("plain text".utf8), named: "Notes.txt"))
        XCTAssertEqual(.storage, DownloadFailure(contentsOf: directory.appendingPathComponent("missing.pdf"),
                                                 filename: "missing.pdf"))
        XCTAssertEqual(.storage, DownloadFailure(contentsOf: directory, filename: "Folder.pdf"))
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
