import XCTest
@testable import MinervaCore

/// The real parsers over responses captured live on 2026-12-05. Every expected value below was also produced by
/// the Android Java sources (jsoup 1.18.3, org.json, kxml2) run over the same files.
final class FixtureTests: XCTestCase {
    private static let isHex32: (String) -> Bool = { $0.count == 32 && $0.unicodeScalars.allSatisfy(CatalogUrls.isHex) }

    func testLibgenSearchPageListsEpubsBeforePdfsOnTheMirror() throws {
        let works = try LibgenHtml.read(Fixtures.data("libgen-middlemarch.html"), "https://libgen.li")
        XCTAssertEqual(18, works.count)
        XCTAssertLessThanOrEqual(works.count, 20)
        XCTAssertEqual(Array(repeating: "epub", count: 15) + Array(repeating: "pdf", count: 3), works.map(\.fileExtension))
        for work in works {
            XCTAssertFalse(work.title.isEmpty, work.id)
            XCTAssertTrue(FixtureTests.isHex32(work.id), work.id)
            XCTAssertEqual("https://libgen.li/get.php?md5=" + work.id, work.downloadUrl)
            XCTAssertTrue(CatalogUrls.isLibgenDownload(work.downloadUrl), work.downloadUrl)
        }
        XCTAssertEqual(Work(id: "b44710290b44c1c4d4d37c579429ab1f", title: "Middlemarch, studio di vita provinciale",
                            creator: "Middlemarch, studio di vita provinciale", detail: "LibGen · 1994",
                            downloadUrl: "https://libgen.li/get.php?md5=b44710290b44c1c4d4d37c579429ab1f", fileExtension: "epub"),
                       works[0])
        XCTAssertEqual("Middlemarch - Tome 1", works[2].title)
        XCTAssertEqual("Eliot, George", works[2].creator)
        XCTAssertEqual("LibGen · 2015", works[2].detail)
        XCTAssertEqual(Work(id: "590cba7dc9a73426e2af1ac1673456cd", title: "Middlemarch", creator: "Eliot, George", detail: "LibGen",
                            downloadUrl: "https://libgen.li/get.php?md5=590cba7dc9a73426e2af1ac1673456cd", fileExtension: "pdf"),
                       works[17])
    }

    func testBooksSearchReadsTheCapturedLibgenPage() async throws {
        let page = try Fixtures.data("libgen-middlemarch.html")
        let transport = FakeTransport { _ in Reply(200, String(decoding: page, as: UTF8.self)) }
        let works = try await CatalogRepository(transport: transport).search(.books, "middlemarch")
        XCTAssertEqual(18, works.count)
        XCTAssertEqual(["https://libgen.li/index.php?req=middlemarch&res=25"], transport.urls)
    }

    func testResolverExtractsTheKeyFromTheCapturedAdsPage() async throws {
        let ads = try Fixtures.data("libgen-ads.html")
        XCTAssertEqual("XD8LQ2KA5K33XKER", LibgenResolver.key(in: ads))
        let md5 = "b44710290b44c1c4d4d37c579429ab1f"
        let cdn = "https://cdn2.booksdl.lc/get.php?md5=" + md5 + "&key=XD8LQ2KA5K33XKER"
        let transport = FakeTransport { request in
            if request.url.path == "/ads.php" { return Reply(200, String(decoding: ads, as: UTF8.self)) }
            if request.url.host == "libgen.li" { return Reply.redirect(cdn) }
            let file = Reply(206, "x")
            file.contentType = "application/epub+zip"
            return file
        }
        let resolved = try await LibgenResolver(transport: transport).resolve("https://libgen.li/get.php?md5=" + md5)
        XCTAssertEqual(cdn, resolved)
        XCTAssertEqual(["https://libgen.li/ads.php?md5=" + md5, "https://libgen.li/get.php?md5=" + md5 + "&key=XD8LQ2KA5K33XKER", cdn],
                       transport.urls)
        XCTAssertTrue(CatalogUrls.isDownloadUrl(resolved, "epub"))
    }

    func testCrossrefDoiMetadataNamesTheSciHubPaper() async throws {
        let metadata = try Fixtures.data("crossref-doi-nature14539.json")
        let transport = FakeTransport { request in
            request.url.host == "sci.bban.top" ? Reply.pdf() : Reply(200, String(decoding: metadata, as: UTF8.self))
        }
        let works = try await CatalogRepository(transport: transport).search(.papers, "https://doi.org/10.1038/nature14539")
        XCTAssertEqual([Work(id: "10.1038/nature14539", title: "Deep learning", creator: "Yann LeCun, Yoshua Bengio, Geoffrey Hinton",
                             detail: "Sci-Hub · 2015", downloadUrl: "https://sci.bban.top/pdf/10.1038/nature14539.pdf", fileExtension: "pdf")],
                       works)
        XCTAssertEqual(["https://sci.bban.top/pdf/10.1038/nature14539.pdf", "https://api.crossref.org/works/10.1038/nature14539"], transport.urls)
    }

    func testCrossrefSearchCandidatesAreProbedOnSciHub() async throws {
        let candidates = try CatalogJson.crossrefSearch(Fixtures.data("crossref-search-deep-learning.json"))
        XCTAssertEqual(8, candidates.count)
        XCTAssertEqual(Work(id: "10.4135/9781506368603.n2", title: "What’s Deep About Deep Learning?", creator: "", detail: "Sci-Hub · 2018",
                            downloadUrl: "https://sci.bban.top/pdf/10.4135/9781506368603.n2.pdf", fileExtension: "pdf"), candidates[0])
        XCTAssertEqual(Work(id: "10.14293/s2199-1006.1.sor-uncat.clzwyuz.v1", title: "Computer Vision, Deep Learning, Deep Reinforcement Learning",
                            creator: "Farshid PirahanSiah", detail: "Sci-Hub · 2019",
                            downloadUrl: "https://sci.bban.top/pdf/10.14293/s2199-1006.1.sor-uncat.clzwyuz.v1.pdf", fileExtension: "pdf"),
                       candidates[7])

        let search = try Fixtures.data("crossref-search-deep-learning.json")
        let transport = FakeTransport { request in
            if request.url.host == "api.crossref.org" { return Reply(200, String(decoding: search, as: UTF8.self)) }
            return request.url.path.contains("mitpress") || request.url.path.contains("9781526493446") ? Reply.pdf() : Reply(404)
        }
        let works = try await CatalogRepository(transport: transport).search(.papers, "deep learning")
        XCTAssertEqual(["10.4135/9781526493446", "10.7551/mitpress/11171.003.0004"], works.map(\.id))
        XCTAssertEqual("Introduction to Deep Learning", works[1].title)
        XCTAssertEqual("Sci-Hub · 2019", works[1].detail)
        XCTAssertEqual(9, transport.requests.count)
    }

    func testArxivKeywordFeedYieldsTwentyPdfs() async throws {
        let feed = try Fixtures.data("arxiv-diffusion-models.xml")
        let transport = FakeTransport { request in
            if request.url.host == "api.crossref.org" { throw TransportError.unreachable("offline") }
            return Reply(200, String(decoding: feed, as: UTF8.self))
        }
        let works = try await CatalogRepository(transport: transport).search(.papers, "diffusion models")
        XCTAssertEqual(20, works.count)
        XCTAssertEqual(Work(id: "http://arxiv.org/abs/2312.03397v1",
                            title: "Generalized Contrastive Divergence: Joint Training of Energy-Based Model and Diffusion Model through Inverse Reinforcement Learning",
                            creator: "Sangwoong Yoon, Dohyun Kwon, Himchan Hwang, Yung-Kyun Noh, Frank C. Park", detail: "2023",
                            downloadUrl: "https://arxiv.org/pdf/2312.03397v1", fileExtension: "pdf"), works[0])
        XCTAssertEqual("Prompt-Free Diffusion: Taking \"Text\" out of Text-to-Image Diffusion Models", works[17].title)
        XCTAssertEqual("Binxu Wang, John J. Vastola", works[19].creator)
        XCTAssertTrue(works.allSatisfy { $0.downloadUrl.hasPrefix("https://arxiv.org/pdf/") && CatalogUrls.isDownloadUrl($0.downloadUrl, "pdf") })
        XCTAssertEqual(CatalogUrls.papers("diffusion models", nil).string, transport.urls.last)
    }

    func testArxivDoiResolvesThroughTheIdFeed() async throws {
        let feed = try Fixtures.data("arxiv-1706.03762.xml")
        let transport = FakeTransport { request in
            request.url.host == "sci.bban.top" ? Reply(404) : Reply(200, String(decoding: feed, as: UTF8.self))
        }
        let works = try await CatalogRepository(transport: transport).search(.papers, "10.48550/arXiv.1706.03762")
        XCTAssertEqual([Work(id: "http://arxiv.org/abs/1706.03762v7", title: "Attention Is All You Need",
                             creator: "Ashish Vaswani, Noam Shazeer, Niki Parmar, Jakob Uszkoreit, Llion Jones, Aidan N. Gomez, Lukasz Kaiser, Illia Polosukhin",
                             detail: "2017", downloadUrl: "https://arxiv.org/pdf/1706.03762v7", fileExtension: "pdf")], works)
        XCTAssertEqual(["https://sci.bban.top/pdf/10.48550/arXiv.1706.03762.pdf",
                        "https://export.arxiv.org/api/query?id_list=1706.03762&max_results=1"], transport.urls)
    }

    func testSemanticScholarSuppliesTheOpenAccessPdf() async throws {
        let paper = try Fixtures.data("semanticscholar-pone0000308.json")
        let transport = FakeTransport { request in
            switch request.url.host {
            case "sci.bban.top": return Reply(404)
            case "export.arxiv.org": return Reply(200, "<feed xmlns='http://www.w3.org/2005/Atom'/>")
            case "www.nature.com": return Reply(206, "%PDF-1.4\n")
            default: return Reply(200, String(decoding: paper, as: UTF8.self))
            }
        }
        let works = try await CatalogRepository(transport: transport).search(.papers, "doi:10.1371/journal.pone.0000308")
        XCTAssertEqual([Work(id: "e93d035dc12252576b9e23a1e72b5f7cf465a5ed",
                             title: "Sharing Detailed Research Data Is Associated with Increased Citation Rate",
                             creator: "Heather A. Piwowar, R. Day, D. Fridsma", detail: "2007",
                             downloadUrl: "https://www.nature.com/articles/npre.2007.361.1.pdf", fileExtension: "pdf")], works)
        XCTAssertEqual("https://api.semanticscholar.org/graph/v1/paper/DOI:10.1371/journal.pone.0000308"
                       + "?fields=paperId,title,authors.name,year,externalIds,openAccessPdf", transport.urls.dropLast().last)
        XCTAssertEqual("https://www.nature.com/articles/npre.2007.361.1.pdf", transport.urls.last, "the link is checked")
    }

    func testGutendexIsTheLastBooksFallback() async throws {
        guard Fixtures.exists("gutendex-middlemarch.json") else { throw XCTSkip("gutendex-middlemarch.json was not captured") }
        let gutendex = try Fixtures.data("gutendex-middlemarch.json")
        let transport = FakeTransport { request in
            request.url.host == "gutendex.com" ? Reply(200, String(decoding: gutendex, as: UTF8.self)) : Reply(200, "<html>No results</html>")
        }
        let works = try await CatalogRepository(transport: transport).search(.books, "middlemarch")
        XCTAssertEqual([Work(id: "145", title: "Middlemarch", creator: "Eliot, George", detail: "Project Gutenberg",
                             downloadUrl: "https://www.gutenberg.org/ebooks/145.epub3.images", fileExtension: "epub")], works)
        XCTAssertEqual(4, transport.requests.count)
        XCTAssertEqual("https://gutendex.com/books?search=middlemarch&copyright=false&mime_type=application%2Fepub%2Bzip", transport.urls.last)
    }
}
