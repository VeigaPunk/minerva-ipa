import Foundation
import SwiftSoup

/// Port of `com.minervaapk.data.LibgenHtml`: reads the libgen.li-family search table
/// (title, author, publisher, year, language, pages, size, extension, mirrors).
enum LibgenHtml {
    private static let limit = 20

    static func read(_ data: Data, _ mirror: String) throws -> [Work] {
        let page = try SwiftSoup.parse(String(decoding: data, as: UTF8.self), mirror + "/")
        var epubs: [Work] = []
        var pdfs: [Work] = []
        var seen = Set<String>()
        for row in try page.select("#tablelibgen tbody tr") {
            let cells = try row.select("> td")
            if cells.count < 9 { continue }
            let fileExtension = JavaString.trim(try cells.get(7).text()).lowercased()
            let epub = fileExtension == "epub"
            if !epub && fileExtension != "pdf" { continue }
            let title = try title(cells.get(0))
            if title.isEmpty { continue }
            guard let md5 = firstMd5(try cells.get(8).html()) else { continue }
            let id = md5.lowercased()
            if !seen.insert(id).inserted { continue }
            let year = JavaString.trim(try cells.get(3).text())
            let isYear = year.unicodeScalars.count == 4 && year.unicodeScalars.allSatisfy { $0.value >= 0x30 && $0.value <= 0x39 }
            let work = Work(id: id, title: title, creator: DisplayText.clean(try cells.get(1).text()),
                            detail: isYear ? "LibGen · " + year : "LibGen",
                            downloadUrl: CatalogUrls.libgenDownload(mirror, id), fileExtension: fileExtension)
            if epub { epubs.append(work) } else { pdfs.append(work) }
        }
        return Array((epubs + pdfs).prefix(limit))
    }

    /// `(?i)md5=([0-9a-f]{32})` with `find()`: the first match anywhere, ASCII case-insensitive.
    static func firstMd5(_ html: String) -> String? {
        let scalars = Array(html.unicodeScalars)
        guard scalars.count >= 36 else { return nil }
        for start in 0...(scalars.count - 36) {
            guard (scalars[start] == "m" || scalars[start] == "M"), (scalars[start + 1] == "d" || scalars[start + 1] == "D"),
                  scalars[start + 2] == "5", scalars[start + 3] == "=" else { continue }
            let digits = scalars[(start + 4)..<(start + 36)]
            if digits.allSatisfy(CatalogUrls.isHex) { return String(String.UnicodeScalarView(digits)) }
        }
        return nil
    }

    /// Series rows carry a short series link next to the full edition title; keep the longest edition link.
    private static func title(_ cell: Element) throws -> String {
        var best = ""
        for link in try cell.select("a[href*=edition.php]") {
            let text = DisplayText.clean(try link.text())
            if text.utf16.count > best.utf16.count { best = text }
        }
        return best
    }
}
