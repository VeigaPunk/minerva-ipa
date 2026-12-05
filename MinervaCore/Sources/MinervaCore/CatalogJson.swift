import Foundation
import SwiftSoup

/// Port of `com.minervaapk.data.CatalogJson`: Gutendex, Semantic Scholar and Crossref responses.
enum CatalogJson {
    /// The body is decoded as UTF-8 with replacement, like Java's InputStreamReader.
    private static func object(_ data: Data) throws -> JSONObject {
        try JSONObject(parsing: String(decoding: data, as: UTF8.self))
    }

    private static func text(_ object: JSONObject, _ name: String) -> String {
        if case .string(let value)? = object.opt(name) { return DisplayText.clean(value) }
        return ""
    }

    private static func creators(_ work: JSONObject) -> String {
        var joined = ""
        if let authors = work.optArray("authors") {
            for index in 0..<authors.count {
                guard let author = authors.optObject(index) else { continue }
                let name = text(author, "name")
                if name.isEmpty { continue }
                if !joined.isEmpty { joined += ", " }
                joined += name
            }
        }
        return joined
    }

    static func books(_ data: Data) throws -> [Work] {
        let results = try object(data).getArray("results")
        var works: [Work] = []
        var index = 0
        while index < results.count && works.count < 20 {
            defer { index += 1 }
            guard let book = results.optObject(index) else { continue }
            guard case .bool(false)? = book.opt("copyright") else { continue }
            let id = book.optLong("id", -1)
            let title = text(book, "title")
            guard let formats = book.optObject("formats"), !title.isEmpty, id > 0 else { continue }
            if let epub = CatalogUrls.catalogDownload(formats.optString("application/epub+zip", ""), .gutenberg) {
                works.append(Work(id: String(id), title: title, creator: creators(book), detail: "Project Gutenberg",
                                  downloadUrl: epub, fileExtension: "epub"))
            }
        }
        return works
    }

    static func semanticScholar(_ data: Data) throws -> [Work] {
        let paper = try object(data)
        guard let pdf = paper.optObject("openAccessPdf") else { return [] }
        if !pdf.isNull("status") {
            let status = pdf.optString("status", "")
            if !["GOLD", "GREEN", "HYBRID", "BRONZE"].contains(where: { JavaString.equalsIgnoreCase($0, status) }) {
                return []
            }
        }
        let url = pdf.optString("url", "")
        if !CatalogUrls.isDownloadUrl(url, "pdf") { return [] }
        let title = text(paper, "title")
        let id = text(paper, "paperId")
        if title.isEmpty || id.isEmpty { throw MalformedResponse("Missing paper metadata") }
        let year = paper.optInt("year", -1)
        return [Work(id: id, title: title, creator: creators(paper),
                     detail: year >= 1000 && year <= 9999 ? String(year) : "Semantic Scholar",
                     downloadUrl: url, fileExtension: "pdf")]
    }

    /// Crossref titles may carry JATS/HTML markup such as `<i>` or `<sub>`.
    private static func markupText(_ value: String) throws -> String {
        DisplayText.clean(try SwiftSoup.parse(value).text())
    }

    private static func crossrefTitle(_ item: JSONObject) throws -> String {
        guard let titles = item.optArray("title") else { return "" }
        if case .string(let value)? = titles.opt(0) { return try markupText(value) }
        return ""
    }

    private static func crossrefCreators(_ item: JSONObject) -> String {
        var joined = ""
        if let authors = item.optArray("author") {
            for index in 0..<authors.count {
                guard let author = authors.optObject(index) else { continue }
                var name = DisplayText.clean(text(author, "given") + " " + text(author, "family"))
                if name.isEmpty { name = text(author, "name") }
                if name.isEmpty { continue }
                if !joined.isEmpty { joined += ", " }
                joined += name
            }
        }
        return joined
    }

    private static func sciHubDetail(_ item: JSONObject) -> String {
        let first = item.optObject("issued")?.optArray("date-parts")?.optArray(0)
        let year = first?.optInt(0, -1) ?? -1
        return year >= 1000 && year <= 9999 ? "Sci-Hub · \(year)" : "Sci-Hub"
    }

    static func crossrefDoi(_ data: Data, _ doi: String, _ pdfUrl: String) throws -> [Work] {
        let message = try object(data).getObject("message")
        let title = try crossrefTitle(message)
        return [Work(id: doi, title: title.isEmpty ? doi : title, creator: crossrefCreators(message),
                     detail: sciHubDetail(message), downloadUrl: pdfUrl, fileExtension: "pdf")]
    }

    static func crossrefSearch(_ data: Data) throws -> [Work] {
        let items = try object(data).getObject("message").getArray("items")
        var works: [Work] = []
        var index = 0
        while index < items.count && works.count < 8 {
            defer { index += 1 }
            guard let item = items.optObject(index) else { continue }
            let doi = text(item, "DOI")
            let title = try crossrefTitle(item)
            if doi.isEmpty || title.isEmpty { continue }
            guard let pdf = try? CatalogUrls.sciHubPdf(doi).toASCIIString() else { continue }
            works.append(Work(id: doi, title: title, creator: crossrefCreators(item), detail: sciHubDetail(item),
                              downloadUrl: pdf, fileExtension: "pdf"))
        }
        return works
    }
}
