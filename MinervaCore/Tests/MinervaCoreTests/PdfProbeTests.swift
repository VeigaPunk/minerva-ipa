import Foundation
import XCTest
@testable import MinervaCore

/// Port of the Android `PdfProbeTest`.
final class PdfProbeTests: XCTestCase {
    private static let arxiv = "https://arxiv.org/pdf/1706.03762v7"

    private func probe(_ link: String, _ replies: [String: Reply]) async throws -> (pdf: Bool, urls: [String], ranges: [String?]) {
        let transport = FakeTransport { replies[$0.url.absoluteString] ?? Reply(404) }
        let pdf = try await CatalogRepository(transport: transport).servesPdf(link)
        return (pdf, transport.urls, transport.requests.map { $0.headers["Range"] })
    }

    func testTheBodyDecidesNotTheLinkOrContentType() async throws {
        let bodies = ["%PDF-1.7": true, "\r\n\u{FEFF}%PDF-1.7\n": true, "": false, "%PDF": false,
                      "<html><a href='paper.pdf'>%PDF</a></html>": false,
                      String(repeating: " ", count: 1020) + "%PDF-1.7": false]
        for (body, expected) in bodies {
            let answer = try await probe(Self.arxiv, [Self.arxiv: Reply(200, body)])
            XCTAssertEqual(expected, answer.pdf, String(body.prefix(40)))
        }
    }

    func testLandingPageBehindDoiRedirectIsNotAPdf() async throws {
        let doi = "https://doi.org/10.1371/journal.pone.0000308"
        let landing = "https://journals.plos.org/plosone/article?id=10.1371/journal.pone.0000308"
        let answer = try await probe(doi, [doi: .redirect(landing), landing: Reply(200, "<!DOCTYPE html><html>")])
        XCTAssertFalse(answer.pdf)
        XCTAssertEqual([doi, landing], answer.urls)
        XCTAssertEqual(["bytes=0-1023", "bytes=0-1023"], answer.ranges)
    }

    func testRedirectedPdfIsAccepted() async throws {
        let abs = "https://arxiv.org/pdf/1706.03762"
        let answer = try await probe(abs, [abs: .redirect("/pdf/1706.03762v7"), Self.arxiv: Reply(206, "%PDF-1.5\n")])
        XCTAssertTrue(answer.pdf)
        XCTAssertEqual([abs, Self.arxiv], answer.urls)
    }

    func testFailuresInsecureHopsAndEndlessRedirectsAreNotPdfs() async throws {
        let paper = "https://example.org/paper", loop = "https://example.org/loop"
        let insecure = try await probe(paper, [paper: .redirect("http://example.org/paper.pdf")])
        XCTAssertFalse(insecure.pdf)
        XCTAssertEqual([paper], insecure.urls, "never asks a cleartext host")
        for link in [loop, Self.arxiv, "http://arxiv.org/pdf/1706.03762v7", "not a url"] {
            let answer = try await probe(link, [loop: .redirect(loop)])
            XCTAssertFalse(answer.pdf, link)
        }
        let offline = CatalogRepository(transport: FakeTransport { _ in throw TransportError.unreachable("offline") })
        let pdf = try await offline.servesPdf(Self.arxiv)
        XCTAssertFalse(pdf)
    }

    /// A DOI whose only open-access link is a landing page reports that there is no PDF.
    func testDoiWithALandingPageOnlyIsReported() async throws {
        let link = "https://x.example/article"
        for (body, found) in [("<html>", false), ("%PDF-1.4", true)] {
            let repo = CatalogRepository(transport: FakeTransport { request in
                switch request.url.host {
                case "export.arxiv.org": return Reply(200, "<feed xmlns='http://www.w3.org/2005/Atom'/>")
                case "api.semanticscholar.org":
                    return Reply(200, "{\"paperId\":\"p\",\"title\":\"T\",\"openAccessPdf\":{\"url\":\"" + link + "\",\"status\":\"GOLD\"}}")
                case "x.example": return Reply(200, body)
                default: return Reply(404)
                }
            })
            if found {
                let works = try await repo.search(.papers, "10.1234/abc")
                XCTAssertEqual([link], works.map(\.downloadUrl))
            } else {
                let message = await searchError(repo, .papers, "10.1234/abc")
                XCTAssertEqual(CatalogRepository.noOpenPdf, message)
            }
        }
    }

    /// A PDF host that cannot be asked right now is worth another try: it does not mean that there is no PDF.
    func testDoiWhosePdfHostIsDownCanBeTriedAgain() async throws {
        for status in [0, 429, 503] {
            let repo = CatalogRepository(transport: FakeTransport { request in
                switch request.url.host {
                case "export.arxiv.org": return Reply(200, "<feed xmlns='http://www.w3.org/2005/Atom'/>")
                case "api.semanticscholar.org":
                    return Reply(200, "{\"paperId\":\"p\",\"title\":\"T\",\"openAccessPdf\":{\"url\":\"https://x.example/a.pdf\",\"status\":\"GOLD\"}}")
                case "x.example":
                    if status == 0 { throw TransportError.unreachable("offline") }
                    return Reply(status)
                default: return Reply(404)
                }
            })
            do {
                _ = try await repo.search(.papers, "10.1234/abc")
                XCTFail("found a PDF")
            } catch let error as SearchError {
                XCTAssertTrue(error.retryable, "\(status)")
                XCTAssertNotEqual(CatalogRepository.noOpenPdf, error.message)
            }
        }
    }
}
