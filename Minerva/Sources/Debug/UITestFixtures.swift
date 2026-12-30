#if DEBUG
import Foundation
import MinervaCore
import UIKit

// UI-test hook, compiled into DEBUG builds only and active only with the `-MinervaUITestFixtures` launch argument.
// Canned responses flow through MinervaCore's real parsers and redirect rules; downloads are simulated.

import SwiftUI

func fixtureDynamicTypeSize() -> DynamicTypeSize? {
    guard AppEnvironment.usesFixtures,
          ProcessInfo.processInfo.environment["MINERVA_DYNAMIC_TYPE"] == "UICTContentSizeCategoryAX2" else { return nil }
    return .accessibility2
}


/// Serves canned catalog responses keyed by host and path.
final class FixtureTransport: HTTPTransport {
    private static let delay: UInt64 = ProcessInfo.processInfo.arguments.contains("-MinervaFixtureQuick") ? 0 : 350_000_000
    private static let requestCount = NSLock()
    private static var requestSerial = 0

    private static let outcome: String? = ProcessInfo.processInfo.arguments.first {
        $0.hasPrefix("-MinervaFixtureOutcome=")
    }.map { String($0.dropFirst("-MinervaFixtureOutcome=".count)) }

    func open(_ request: HTTPRequest) async throws -> HTTPResponse {
        let retry: Bool = {
            Self.requestCount.lock()
            defer { Self.requestCount.unlock() }
            Self.requestSerial += 1
            return Self.outcome != nil && Self.requestSerial > 4
        }()
        // Keep the actual loading panel long enough for XCTest to observe a repeated failure.
        let delay = Self.delay + (retry ? 2_000_000_000 : 0)
        try await Task.sleep(nanoseconds: delay)
        let url = request.url
        let host = url.host?.lowercased() ?? ""
        let path = url.path
        switch host {
        case "libgen.li", "libgen.bz", "libgen.vg":
            guard path == "/index.php" else { return FixtureResponse(status: 404, type: "text/html", body: Data()) }
            switch Self.outcome {
            case "timeout": throw TransportError.timedOut
            case "unreachable": throw TransportError.unreachable("Test mirror offline")
            case "blocked": return FixtureResponse(status: 403, type: "text/html", body: Data())
            case "empty": return FixtureResponse(status: 200, type: "text/html", body: FixtureData.libgenEmpty)
            default: break
            }
            let term = Self.query(url, "req")
            let page = host == "libgen.li" && term.contains("middlemarch")
                ? FixtureData.libgenMiddlemarch
                : FixtureData.libgenEmpty
            return FixtureResponse(status: 200, type: "text/html; charset=utf-8", body: page)
        case "gutendex.com":
            switch Self.outcome {
            case "timeout": throw TransportError.timedOut
            case "unreachable": throw TransportError.unreachable("Test catalog offline")
            case "blocked": throw TransportError.unreachable("Test final source offline")
            default: break
            }
            return FixtureResponse(status: 200, type: "application/json", body: FixtureData.gutendexEmpty)
        case "api.crossref.org":
            guard path == "/works" else { return FixtureResponse(status: 404, type: "text/plain", body: Data()) }
            let term = Self.query(url, "query.bibliographic")
            let json = term.contains("attention") ? FixtureData.crossrefAttention : FixtureData.crossrefEmpty
            return FixtureResponse(status: 200, type: "application/json", body: json)
        case "sci.bban.top":
            // The catalog only probes headers; a PDF content type is a hit.
            return FixtureResponse(status: 200, type: "application/pdf", body: Data(), length: 1_204_811)
        case "export.arxiv.org":
            return FixtureResponse(status: 200, type: "application/atom+xml; charset=UTF-8", body: FixtureData.arxivEmpty)
        default:
            throw TransportError.unreachable("No fixture for \(host)")
        }
    }

    private static func query(_ url: URL, _ name: String) -> String {
        let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == name }?.value ?? ""
        return value.replacingOccurrences(of: "+", with: " ").lowercased()
    }
}

private final class FixtureResponse: HTTPResponse {
    let status: Int
    let contentType: String?
    let expectedContentLength: Int64
    private let data: Data

    init(status: Int, type: String, body: Data, length: Int64? = nil) {
        self.status = status
        contentType = type
        data = body
        expectedContentLength = length ?? Int64(body.count)
    }

    func header(_ name: String) -> String? {
        switch name.lowercased() {
        case "content-type": return contentType
        case "content-length": return String(expectedContentLength)
        default: return nil
        }
    }

    func body(limit: Int) async throws -> Data {
        if data.count > limit { throw CatalogLimitError.tooLarge }
        return data
    }

    func close() {}
}

/// Simulated download: Preparing… for 0.6 s, then 0 → 100 % over ~10 s, then a small valid EPUB/PDF in Documents.
/// Slow on purpose so UI-test screenshots can catch the progress; the opt-in first-step pause also guards the toast.
@MainActor
final class FixtureDownloader {
    func run(_ work: Work, _ ticket: DownloadLedger.Ticket, center: DownloadCenter) -> Task<Void, Never> {
        Task {
            defer { center.preparationFinished(work.id, ticket: ticket) }
            do {
                let filename = try DownloadNames.filename(work.title, work.fileExtension)
                try await Task.sleep(nanoseconds: 600_000_000)
                center.began(ticket)
                let epub = work.fileExtension == "epub"
                let total: Int64 = epub ? 1_143_210 : 2_411_724
                let steps: Int64 = 40
                for step in 1...steps {
                    try await Task.sleep(nanoseconds: 250_000_000)
                    center.progressed(ticket, DownloadProgress(written: total * step / steps, expected: total))
                    if step == 1 && ProcessInfo.processInfo.arguments.contains("-MinervaFixturePause") {
                        try await Task.sleep(nanoseconds: 8_000_000_000)
                    }
                }
                try Task.checkCancellation()
                let data = epub ? FixtureFiles.epub(for: work) : FixtureFiles.pdf(for: work)
                center.finished(ticket, try DownloadFiles.write(data, as: filename))
            } catch is CancellationError {
                center.withdrawn(ticket)
            } catch {
                center.failed(ticket, .storage)
            }
        }
    }
}

// MARK: - Canned responses

private enum FixtureData {
    /// Same table shape as the live libgen.li search page (Tests/MinervaCoreTests/Fixtures/libgen-middlemarch.html).
    static let libgenMiddlemarch = Data(libgenPage(rows: [
        libgenRow(id: 97_310_442, edition: 140_882_115, md5: "c088e97590e1cc9fab0a1eb810aacf37",
                  title: "Middlemarch", series: "Penguin Classics", author: "middlemarch",
                  publisher: "Penguin Classics", year: "2003", pages: "880", size: "1 MB", ext: "epub"),
        libgenRow(id: 3_197_614, edition: 138_204_771, md5: "d978770ee66cc687a3a18df18cd9b66f",
                  title: "Middlemarch: An Authoritative Text, Backgrounds, Criticism", series: "Norton Critical Editions",
                  author: "George Eliot; Bert G. Hornback (ed.)", publisher: "W. W. Norton & Company", year: "2000",
                  pages: "672", size: "4 MB", ext: "pdf"),
        libgenRow(id: 96_844_207, edition: 140_550_309, md5: "faa7690aeca47ced757834af058576c7",
                  title: "Middlemarch: A Study of Provincial Life", series: "Oxford World's Classics",
                  author: "George Eliot; David Carroll (ed.); Felicia Bonaparte (intro.)",
                  publisher: "Oxford University Press", year: "2008", pages: "838", size: "2 MB", ext: "epub"),
        libgenRow(id: 1_402_388, edition: 137_655_020, md5: "ae4cf810d77d9fc7f33b9672d2b70bc4",
                  title: "Middlemarch", series: "Wordsworth Classics", author: "George Eliot",
                  publisher: "Wordsworth Editions", year: "1994", pages: "688", size: "2 MB", ext: "pdf"),
        libgenRow(id: 97_002_951, edition: 140_610_877, md5: "ef9761bd9ece3f1a4a61728c17ad63f9",
                  title: "Middlemarch", series: nil, author: "George Eliot",
                  publisher: "Vintage Classics", year: "2007", pages: "880", size: "1 MB", ext: "epub"),
        // Filtered by the parser: only EPUB and PDF rows become results.
        libgenRow(id: 98_120_064, edition: 141_301_552, md5: "43284a8a7ef44087c37812278f8ca5af",
                  title: "Middlemarch", series: nil, author: "George Eliot",
                  publisher: "Project Gutenberg", year: "2011", pages: "0", size: "2 MB", ext: "mobi"),
    ]).utf8)
    static let libgenEmpty = Data(libgenPage(rows: []).utf8)

    static func libgenPage(rows: [String]) -> String {
        """
        <!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Library Genesis</title></head><body>
        <div class="container-fluid"><table class="table  table-striped" id="tablelibgen"><thead><tr>
        <th scope="col" class="first_col"><nobr>ID Time add. Title Series</nobr></th>
        <th scope="col"><nobr>Author(s)</nobr></th>
        <th scope="col"><nobr>Publisher</nobr></th>
        <th scope="col"><nobr>Year</nobr></th>
        <th scope="col">Language</th>
        <th scope="col">Pages</th>
        <th scope="col"><nobr>Size</nobr></th>
        <th scope="col"><nobr>Ext.</nobr></th>
        <th scope="col">Mirrors</th>
        </tr></thead><tbody>\(rows.joined(separator: "\n"))</tbody></table></div></body></html>
        """
    }

    static func libgenRow(id: Int, edition: Int, md5: String, title: String, series: String?, author: String,
                          publisher: String, year: String, pages: String, size: String, ext: String) -> String {
        let seriesLink = series.map { "<a href=\"series.php?id=\(id % 9_973)\"><i>\(html($0))</i></a><br>" } ?? ""
        return """
        <tr>
        <td>\(seriesLink)<a data-toggle="tooltip" data-placement="right" data-html="true" \
        title="Add/Edit : 2022-03-08/2022-03-08; ID: \(id)<br>\(html(title)) - \(html(author))" \
        href="edition.php?id=\(edition)">\(html(title)) <i></i></a>
        <nobr><span class="badge badge-primary"><a data-toggle="tooltip" data-placement="bottom" data-html="true" title="Book">b</a></span>
        <span class="badge badge-secondary">f \(id / 31)</span></nobr>
        </td>
        <td>\(html(author))</td>
        <td>\(html(publisher))</td>
        <td><nobr>\(year)</nobr></td>
        <td>English</td>
        <td>\(pages)</td>
        <td><nobr><a href="/file.php?id=\(id)">\(size)</a></nobr></td>
        <td>\(ext)</td>
        <td><a data-toggle="tooltip" data-placement="bottom" data-html="true" title="libgen" href="/ads.php?md5=\(md5)"><span class="badge badge-primary">1</span></a> \
        <a data-toggle="tooltip" data-placement="bottom" data-html="true" title="anna's archive" href="https://annas-archive.org/md5/\(md5)"><span class="badge badge-primary">2</span></a></td>
        </tr>
        """
    }

    static let gutendexEmpty = Data(#"{"count":0,"next":null,"previous":null,"results":[]}"#.utf8)

    static let crossrefAttention = Data(#"""
    {"status":"ok","message-type":"work-list","message-version":"1.0.0","message":{"facets":{},"total-results":2381904,"items":[
    {"DOI":"10.48550/arXiv.1706.03762","title":["Attention Is All You Need"],"author":[{"given":"Ashish","family":"Vaswani","sequence":"first"},{"given":"Noam","family":"Shazeer","sequence":"additional"},{"given":"Niki","family":"Parmar","sequence":"additional"},{"given":"Jakob","family":"Uszkoreit","sequence":"additional"},{"given":"Llion","family":"Jones","sequence":"additional"},{"given":"Aidan N.","family":"Gomez","sequence":"additional"},{"given":"Łukasz","family":"Kaiser","sequence":"additional"},{"given":"Illia","family":"Polosukhin","sequence":"additional"}],"issued":{"date-parts":[[2017]]},"publisher":"arXiv"},
    {"DOI":"10.48550/arXiv.2103.03404","title":["Attention is Not All You Need: Pure Attention Loses Rank Doubly Exponentially with Depth"],"author":[{"given":"Yihe","family":"Dong","sequence":"first"},{"given":"Jean-Baptiste","family":"Cordonnier","sequence":"additional"},{"given":"Andreas","family":"Loukas","sequence":"additional"}],"issued":{"date-parts":[[2021]]},"publisher":"arXiv"},
    {"DOI":"10.18653/v1/D15-1166","title":["Effective Approaches to Attention-based Neural Machine Translation"],"author":[{"given":"Minh-Thang","family":"Luong","sequence":"first"},{"given":"Hieu","family":"Pham","sequence":"additional"},{"given":"Christopher D.","family":"Manning","sequence":"additional"}],"issued":{"date-parts":[[2015]]},"publisher":"Association for Computational Linguistics"},
    {"DOI":"10.48550/arXiv.1409.0473","title":["Neural Machine Translation by Jointly Learning to Align and Translate"],"author":[{"given":"Dzmitry","family":"Bahdanau","sequence":"first"},{"given":"Kyunghyun","family":"Cho","sequence":"additional"},{"given":"Yoshua","family":"Bengio","sequence":"additional"}],"issued":{"date-parts":[[2014]]},"publisher":"arXiv"}
    ],"items-per-page":8,"query":{"start-index":0,"search-terms":null}}}
    """#.utf8)

    static let crossrefEmpty = Data(#"""
    {"status":"ok","message-type":"work-list","message-version":"1.0.0","message":{"facets":{},"total-results":0,"items":[],"items-per-page":8,"query":{"start-index":0,"search-terms":null}}}
    """#.utf8)

    static let arxivEmpty = Data(#"""
    <?xml version='1.0' encoding='UTF-8'?>
    <feed xmlns:opensearch="http://a9.com/-/spec/opensearch/1.1/" xmlns:arxiv="http://arxiv.org/schemas/atom" xmlns="http://www.w3.org/2005/Atom">
      <id>https://arxiv.org/api/fixture</id>
      <title>arXiv Query: fixture</title>
      <updated>2026-12-05T00:00:00Z</updated>
      <opensearch:itemsPerPage>0</opensearch:itemsPerPage>
      <opensearch:totalResults>0</opensearch:totalResults>
      <opensearch:startIndex>0</opensearch:startIndex>
    </feed>
    """#.utf8)

    private static func html(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

// MARK: - Downloaded files

private enum FixtureFiles {
    private static let note = "Written by Minerva's UI-test fixture downloader. A real download comes from the catalog."

    /// One-page PDF via UIKit's renderer: opens in Files, Books and Quick Look.
    @MainActor
    static func pdf(for work: Work) -> Data {
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            let title: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 24)]
            let body: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 13)]
            (work.title as NSString).draw(in: CGRect(x: 72, y: 72, width: 468, height: 120), withAttributes: title)
            (work.creator as NSString).draw(in: CGRect(x: 72, y: 200, width: 468, height: 60), withAttributes: body)
            (note as NSString).draw(in: CGRect(x: 72, y: 270, width: 468, height: 60), withAttributes: body)
        }
    }

    /// Minimal valid EPUB 3: `mimetype` stored first, container, package, nav and one chapter.
    static func epub(for work: Work) -> Data {
        let title = xml(work.title)
        let creator = xml(work.creator.isEmpty ? "Unknown" : work.creator)
        let container = """
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
        </container>
        """
        let package = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid" xml:lang="en">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:identifier id="uid">urn:minerva:fixture:\(xml(work.id))</dc:identifier>
            <dc:title>\(title)</dc:title>
            <dc:creator>\(creator)</dc:creator>
            <dc:language>en</dc:language>
            <meta property="dcterms:modified">2026-12-05T00:00:00Z</meta>
          </metadata>
          <manifest>
            <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
            <item id="chapter" href="chapter.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine><itemref idref="chapter"/></spine>
        </package>
        """
        let nav = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="en">
          <head><title>\(title)</title></head>
          <body><nav epub:type="toc"><ol><li><a href="chapter.xhtml">\(title)</a></li></ol></nav></body>
        </html>
        """
        let chapter = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xml:lang="en">
          <head><title>\(title)</title></head>
          <body><h1>\(title)</h1><p>\(creator)</p><p>\(xml(note))</p></body>
        </html>
        """
        return StoredZip.archive([
            ("mimetype", Data("application/epub+zip".utf8)),
            ("META-INF/container.xml", Data(container.utf8)),
            ("OEBPS/content.opf", Data(package.utf8)),
            ("OEBPS/nav.xhtml", Data(nav.utf8)),
            ("OEBPS/chapter.xhtml", Data(chapter.utf8)),
        ])
    }

    private static func xml(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// ZIP writer with stored (uncompressed) entries, enough for an EPUB container.
private enum StoredZip {
    static func archive(_ entries: [(name: String, data: Data)]) -> Data {
        var output = Data()
        var directory = Data()
        // 2026-12-05 12:00 in MS-DOS format.
        let time: UInt16 = 12 << 11
        let date: UInt16 = UInt16((2026 - 1980) << 9 | 12 << 5 | 5)
        for entry in entries {
            let name = Data(entry.name.utf8)
            let crc = crc32(entry.data)
            let size = UInt32(entry.data.count)
            let offset = UInt32(output.count)

            output.append(le32(0x0403_4B50))
            output.append(le16(20))           // version needed
            output.append(le16(0x0800))       // flags: UTF-8 names
            output.append(le16(0))            // method: stored
            output.append(le16(time))
            output.append(le16(date))
            output.append(le32(crc))
            output.append(le32(size))
            output.append(le32(size))
            output.append(le16(UInt16(name.count)))
            output.append(le16(0))            // extra length
            output.append(name)
            output.append(entry.data)

            directory.append(le32(0x0201_4B50))
            directory.append(le16(20))        // version made by
            directory.append(le16(20))        // version needed
            directory.append(le16(0x0800))
            directory.append(le16(0))
            directory.append(le16(time))
            directory.append(le16(date))
            directory.append(le32(crc))
            directory.append(le32(size))
            directory.append(le32(size))
            directory.append(le16(UInt16(name.count)))
            directory.append(le16(0))         // extra length
            directory.append(le16(0))         // comment length
            directory.append(le16(0))         // disk number
            directory.append(le16(0))         // internal attributes
            directory.append(le32(0))         // external attributes
            directory.append(le32(offset))
            directory.append(name)
        }
        let directoryOffset = UInt32(output.count)
        output.append(directory)
        output.append(le32(0x0605_4B50))
        output.append(le16(0))
        output.append(le16(0))
        output.append(le16(UInt16(entries.count)))
        output.append(le16(UInt16(entries.count)))
        output.append(le32(UInt32(directory.count)))
        output.append(le32(directoryOffset))
        output.append(le16(0))
        return output
    }

    private static func le16(_ value: UInt16) -> Data {
        Data([UInt8(value & 0xFF), UInt8(value >> 8)])
    }

    private static func le32(_ value: UInt32) -> Data {
        Data([UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8(value >> 24)])
    }

    private static let crcTable: [UInt32] = (0..<256).map { index -> UInt32 in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1
        }
        return value
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}
#endif
