import XCTest
@testable import MinervaCore

/// Port of the Android `CatalogMetadataTest`.
final class CatalogMetadataTests: XCTestCase {
    func testLibgenRowsYieldEpubThenPdfDownloadsOnTheSameMirror() throws {
        let pdfMd5 = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", epubMd5 = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
        let html = Libgen.page(
            Libgen.row("<a href=\"edition.php?id=1\">Paper  book</a>", "P. Author", "2001", "PDF", Libgen.mirrors(pdfMd5)),
            Libgen.row("<a href=\"series.php?id=9\">Dune</a><a href=\"edition.php?id=2\">Dune</a><br>"
                + "<a href=\"edition.php?id=2\">Tom &amp; Jerry &eacute;t&eacute;</a>", "A &amp; B", "n/a", "epub", Libgen.mirrors(epubMd5)),
            Libgen.row("<a href=\"edition.php?id=3\">Comic</a>", "C", "1999", "cbr", Libgen.mirrors("cccccccccccccccccccccccccccccccc")),
            Libgen.row("<a href=\"edition.php?id=4\">Duplicate</a>", "D", "2002", "epub", Libgen.mirrors(epubMd5.uppercased())),
            Libgen.row("<a href=\"edition.php?id=5\">No mirror</a>", "E", "2003", "epub", "<a href=\"/elsewhere\">x</a>"),
            Libgen.row("<a href=\"series.php?id=6\">Only series</a>", "F", "2004", "epub", Libgen.mirrors("dddddddddddddddddddddddddddddddd")),
            "<tr><td>short</td><td>row</td></tr>")
        let works = try LibgenHtml.read(utf8(html), "https://libgen.bz")
        XCTAssertEqual(2, works.count)
        let epub = works[0]
        XCTAssertEqual(epubMd5, epub.id)
        XCTAssertEqual("Tom & Jerry été", epub.title)
        XCTAssertEqual("A & B", epub.creator)
        XCTAssertEqual("LibGen", epub.detail)
        XCTAssertEqual("epub", epub.fileExtension)
        XCTAssertEqual("https://libgen.bz/get.php?md5=" + epubMd5, epub.downloadUrl)
        let pdf = works[1]
        XCTAssertEqual("Paper book", pdf.title)
        XCTAssertEqual("P. Author", pdf.creator)
        XCTAssertEqual("LibGen · 2001", pdf.detail)
        XCTAssertEqual("pdf", pdf.fileExtension)
        XCTAssertEqual("https://libgen.bz/get.php?md5=" + pdfMd5.lowercased(), pdf.downloadUrl)
        XCTAssertTrue(CatalogUrls.isLibgenDownload(pdf.downloadUrl))
        XCTAssertTrue(try LibgenHtml.read(utf8("<html><body>No results</body></html>"), "https://libgen.li").isEmpty)
    }

    func testCrossrefMetadataBecomesSciHubPapers() throws {
        let doiJson = "{\"message\":{\"DOI\":\"10.1234/x\",\"title\":[\"A <i>quantum</i>&amp;\\n study\"],"
            + "\"author\":[{\"given\":\"Ada\",\"family\":\"Lovelace\"},{\"name\":\"CERN Team\"},{\"family\":\"Solo\"}],"
            + "\"issued\":{\"date-parts\":[[2020,5,1]]}}}"
        let paper = try CatalogJson.crossrefDoi(utf8(doiJson), "10.1234/x", "https://sci.bban.top/pdf/10.1234/x.pdf")[0]
        XCTAssertEqual("10.1234/x", paper.id)
        XCTAssertEqual("A quantum& study", paper.title)
        XCTAssertEqual("Ada Lovelace, CERN Team, Solo", paper.creator)
        XCTAssertEqual("Sci-Hub · 2020", paper.detail)
        XCTAssertEqual("https://sci.bban.top/pdf/10.1234/x.pdf", paper.downloadUrl)
        XCTAssertEqual("pdf", paper.fileExtension)
        let untitled = try CatalogJson.crossrefDoi(utf8("{\"message\":{\"issued\":{\"date-parts\":[[null]]}}}"), "10.1/y", "u")[0]
        XCTAssertEqual("10.1/y", untitled.title)
        XCTAssertEqual("Sci-Hub", untitled.detail)

        var items = ""
        for index in 0..<10 {
            items += ",{\"DOI\":\"10.1234/item(\(index))\",\"title\":[\"Item \(index)\"],\"issued\":{\"date-parts\":[[1999]]}}"
        }
        let search = "{\"message\":{\"items\":[{\"DOI\":\"\",\"title\":[\"No DOI\"]},{\"DOI\":\"10.1234/untitled\",\"title\":[]}"
            + items + "]}}"
        let found = try CatalogJson.crossrefSearch(utf8(search))
        XCTAssertEqual(8, found.count)
        XCTAssertEqual("Item 0", found[0].title)
        XCTAssertEqual("Sci-Hub · 1999", found[0].detail)
        XCTAssertEqual("https://sci.bban.top/pdf/10.1234/item%280%29.pdf", found[0].downloadUrl)
        XCTAssertEqual("10.1234/item(7)", found[7].id)
    }

    func testSciHubAndCrossrefUrlsEncodeEveryDoiSegment() throws {
        let doi = "10.1002/(SICI)1097-4636(199706)35:4<x>;2-B?a&b"
        XCTAssertEqual("https://sci.bban.top/pdf/10.1002/%28SICI%291097-4636%28199706%2935%3A4%3Cx%3E%3B2-B%3Fa%26b.pdf",
                       try CatalogUrls.sciHubPdf(doi).string)
        XCTAssertEqual("https://api.crossref.org/works/10.1002/%28SICI%291097-4636%28199706%2935%3A4%3Cx%3E%3B2-B%3Fa%26b",
                       try CatalogUrls.crossrefDoi(doi).string)
        XCTAssertEqual("https://api.crossref.org/works?query.bibliographic=S%C3%A3o+%26+C%2B%2B&rows=8&select=DOI,title,author,issued,publisher",
                       CatalogUrls.crossrefSearch("São & C++").string)
        XCTAssertEqual("https://libgen.li/index.php?req=S%C3%A3o+%26+C%2B%2B&res=25",
                       CatalogUrls.libgenSearch("https://libgen.li", "São & C++").string)
        XCTAssertEqual("10.1234/abc", CatalogUrls.doi("https://doi.org/10.1234/abc.;,"))
        XCTAssertThrowsError(try CatalogUrls.sciHubPdf("10.1234//x"))
    }

    func testNewProviderOriginsAreExactHosts() throws {
        for host in ["libgen.li", "LIBGEN.BZ", "libgen.vg"] {
            XCTAssertTrue(CatalogUrls.allowedRedirect(try JavaURI("https://" + host + "/index.php"), .libgen), host)
        }
        for host in ["sci.bban.top", "sci-hub.ren", "sci-hub.se", "sci-hub.st", "Sci-Hub.RU"] {
            XCTAssertTrue(CatalogUrls.allowedRedirect(try JavaURI("https://" + host + "/pdf/x"), .sciHub), host)
        }
        XCTAssertTrue(CatalogUrls.allowedRedirect(try JavaURI("https://api.crossref.org/works"), .crossref))
        XCTAssertFalse(CatalogUrls.allowedRedirect(try JavaURI("http://libgen.li/x"), .libgen))
        XCTAssertFalse(CatalogUrls.allowedRedirect(try JavaURI("https://libgen.is/x"), .libgen))
        XCTAssertFalse(CatalogUrls.allowedRedirect(try JavaURI("https://mirror.libgen.li/x"), .libgen))
        XCTAssertFalse(CatalogUrls.allowedRedirect(try JavaURI("https://sci-hub.ru.example/x"), .sciHub))
        XCTAssertFalse(CatalogUrls.allowedRedirect(try JavaURI("https://sci-hub.se/x"), .crossref))
        XCTAssertFalse(CatalogUrls.allowedRedirect(try JavaURI("https://crossref.org/works"), .crossref))
        XCTAssertTrue(CatalogUrls.isDownloadUrl("https://cdn3.booksdl.lc/get.php?md5=x&key=y", "epub"))
        XCTAssertTrue(CatalogUrls.isDownloadUrl("https://sci.bban.top/pdf/10.1234/x.pdf", "pdf"))
        for url in ["http://cdn3.booksdl.lc/a", "https://cdn3.booksdl.lc", "https://u:p@cdn3.booksdl.lc/a", "file:///sdcard/a"] {
            XCTAssertFalse(CatalogUrls.isDownloadUrl(url, "epub"), url)
        }
        XCTAssertFalse(CatalogUrls.isDownloadUrl("https://cdn3.booksdl.lc/a", "cbr"))
    }

    func testLibgenDownloadsAreKnownMirrorGetPhpWithMd5() {
        let md5 = "0123456789abcdef0123456789ABCDEF"
        XCTAssertTrue(CatalogUrls.isLibgenDownload("https://libgen.li/get.php?md5=" + md5))
        XCTAssertTrue(CatalogUrls.isLibgenDownload("https://LIBGEN.VG/get.php?key=x&md5=" + md5))
        let rejected: [String?] = ["http://libgen.li/get.php?md5=" + md5, "https://libgen.is/get.php?md5=" + md5,
                                   "https://libgen.li/ads.php?md5=" + md5, "https://libgen.li/get.php?md5=" + md5.dropFirst(),
                                   "https://libgen.li/get.php?md5=" + md5 + "0", "https://u@libgen.li/get.php?md5=" + md5,
                                   "https://libgen.li:8443/get.php?md5=" + md5, "https://libgen.li/get.php", "not a url", nil]
        for url in rejected {
            XCTAssertFalse(CatalogUrls.isLibgenDownload(url), String(describing: url))
        }
    }

    func testQueryStringsKeepLiteralPunctuationAndUnicode() throws {
        XCTAssertEqual("https://gutendex.com/books?search=S%C3%A3o+%26+C%2B%2B&copyright=false&mime_type=application%2Fepub%2Bzip",
                       CatalogUrls.books("São & C++").string)
        XCTAssertEqual("search_query=all%3Aquantum+%26+space&start=0&max_results=20", papers("quantum & space").rawQuery)
        XCTAssertEqual("id_list=2301.00456v2&max_results=1", papers("arXiv:2301.00456v2").rawQuery)
        XCTAssertEqual("id_list=hep-th%2F9901001&max_results=1", papers("hep-th/9901001").rawQuery)
        XCTAssertEqual("id_list=2301.00456&max_results=1", papers("https://doi.org/10.48550/arXiv.2301.00456").rawQuery)
        for prefix in ["", "doi:", "DOI: ", "http://doi.org/", "https://doi.org/"] {
            XCTAssertEqual("search_query=doi%3A10.1234%2FA%2BB%3FC%23D&max_results=1", papers(prefix + "10.1234/A+B?C#D").rawQuery, prefix)
        }
        XCTAssertNil(CatalogUrls.doi("words 10.1234/a"))
        let s2 = try CatalogUrls.semanticScholar("10.1234/A+B?C#D")
        XCTAssertEqual("/graph/v1/paper/DOI:10.1234/A%2BB%3FC%23D", s2.rawPath)
        XCTAssertEqual("fields=paperId,title,authors.name,year,externalIds,openAccessPdf", s2.rawQuery)
    }

    private func papers(_ query: String) -> JavaURI { CatalogUrls.papers(query, CatalogUrls.doi(query)) }

    func testRedirectOriginsAreScopedAndNeverDowngraded() throws {
        XCTAssertTrue(CatalogUrls.allowedRedirect(try JavaURI("https://www.gutenberg.org/a"), .gutenberg))
        for host in ["arxiv.org", "export.arxiv.org"] {
            XCTAssertTrue(CatalogUrls.allowedRedirect(try JavaURI("https://" + host + "/x"), .arxiv), host)
        }
        for url in ["http://arxiv.org/x", "https://arxiv.org.example/x", "https://notarxiv.org/x",
                    "https://arxiv.org@other.example/x", "https://user@arxiv.org/x", "https://arxiv.org:8080/x",
                    "https://other.arxiv.org/x", "https://gutendex.com/x"] {
            XCTAssertFalse(CatalogUrls.allowedRedirect(try JavaURI(url), .arxiv), url)
        }
        XCTAssertFalse(CatalogUrls.allowedRedirect(try JavaURI("https://example.semanticscholar.org/"), .semanticScholar))
        XCTAssertNil(CatalogUrls.catalogDownload("http://gutenberg.org.evil.example/a", .gutenberg))
    }

    func testBooksRequirePublicDomainEpubAndDisplayPlainMetadata() throws {
        let good = "{\"id\":7,\"copyright\":false,\"title\":\"  \u{00a0}Test\\nbook  \",\"authors\":[{\"name\":\"A\\t B\"},{\"name\":\"C\"}],"
            + "\"formats\":{\"application/epub+zip\":\"http://www.gutenberg.org/ebooks/7.epub3.images\"}}"
        let works = try CatalogJson.books(utf8("{\"results\":[" + good + "," + good.replacingOccurrences(of: "false", with: "true") + ","
            + good.replacingOccurrences(of: "application/epub+zip", with: "text/html") + ","
            + good.replacingOccurrences(of: "www.gutenberg.org", with: "not-gutenberg.org") + "]}"))
        XCTAssertEqual(1, works.count)
        let work = works[0]
        XCTAssertEqual("7", work.id)
        XCTAssertEqual("Test book", work.title)
        XCTAssertEqual("A B, C", work.creator)
        XCTAssertEqual("Project Gutenberg", work.detail)
        XCTAssertEqual("https://www.gutenberg.org/ebooks/7.epub3.images", work.downloadUrl)
        XCTAssertEqual("epub", work.fileExtension)
    }

    func testOnlyLegitimateOpenAccessPdfsAreReturned() throws {
        let begin = "{\"paperId\":\"abc\",\"title\":\"My paper\",\"year\":2012,\"authors\":[{\"name\":\"Ána\"}],\"openAccessPdf\":"
        let url = "\"url\":\"https://publisher.example/file.pdf?sig=abc%2Bdef\""
        for status in ["", ",\"status\":null", ",\"status\":\"GOLD\"", ",\"status\":\"GREEN\"", ",\"status\":\"HYBRID\"", ",\"status\":\"BRONZE\""] {
            let work = try XCTUnwrap(try CatalogJson.semanticScholar(utf8(begin + "{" + url + status + "}}")).first, status)
            XCTAssertEqual("2012", work.detail)
            XCTAssertEqual("Ána", work.creator)
            XCTAssertEqual("https://publisher.example/file.pdf?sig=abc%2Bdef", work.downloadUrl)
            XCTAssertEqual("pdf", work.fileExtension)
        }
        for pdf in ["null", "{}", "{" + url + ",\"status\":\"CLOSED\"}", "{" + url + ",\"status\":\"unknown\"}",
                    "{\"url\":\"http://example.org/x\"}", "{\"url\":\"file:///sdcard/secret\"}", "{\"url\":\"https://u:p@example.org/x\"}"] {
            XCTAssertTrue(try CatalogJson.semanticScholar(utf8(begin + pdf + "}")).isEmpty, pdf)
        }
    }

    func testAtomPapersUseOnlyNamespaceCorrectMetadataAndArxivPdfs() throws {
        let entry = "<entry><id>http://arxiv.org/abs/2301.00001</id><x:title>Wrong title</x:title><title>Math\n &amp;  art</title>"
            + "<author><name>A</name></author><author><name>B\n C</name></author><published>2023-01-01T00:00:00Z</published>"
            + "<link type='application/pdf' href='http://arxiv.org/pdf/2301.00001'/></entry>"
        let xml = "<feed xmlns='http://www.w3.org/2005/Atom' xmlns:x='urn:other'>" + entry
            + entry.replacingOccurrences(of: "http://arxiv.org/pdf", with: "https://other.example/pdf") + "</feed>"
        let works = try ArxivFeed.read(utf8(xml))
        XCTAssertEqual(1, works.count)
        let paper = works[0]
        XCTAssertEqual("Math & art", paper.title)
        XCTAssertEqual("A, B C", paper.creator)
        XCTAssertEqual("2023", paper.detail)
        XCTAssertEqual("https://arxiv.org/pdf/2301.00001", paper.downloadUrl)
        XCTAssertThrowsError(try ArxivFeed.read(utf8("<!DOCTYPE feed [<!ENTITY x 'forbidden'>]>" + xml))) {
            XCTAssertTrue($0 is MalformedResponse, "\($0)")
        }
        XCTAssertThrowsError(try ArxivFeed.read(utf8("<html/>"))) { XCTAssertTrue($0 is MalformedResponse, "\($0)") }
    }
}
