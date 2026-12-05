import Foundation

/// Port of `com.minervaapk.data.CatalogUrls`: request URLs, DOI/arXiv recognition and per-source host allow-lists.
public enum CatalogUrls {
    enum Source { case libgen, sciHub, crossref, gutenberg, arxiv, semanticScholar }

    static let libgenMirrors = ["https://libgen.li", "https://libgen.bz", "https://libgen.vg"]
    private static let libgenHosts = ["libgen.li", "libgen.bz", "libgen.vg"]
    private static let sciHubHosts = ["sci.bban.top", "sci-hub.ren", "sci-hub.se", "sci-hub.st", "sci-hub.ru"]
    private static let arxivAPI = "https://export.arxiv.org/api/query?"

    private static func form(_ value: String) -> String { JavaString.form(value) }

    /// URLs built here are valid by construction; a failure would be a programming error, as in Java.
    private static func create(_ string: String) -> JavaURI {
        do { return try JavaURI(string) } catch { preconditionFailure("Invalid catalog URL \(string)") }
    }

    static func books(_ query: String) -> JavaURI {
        create("https://gutendex.com/books?search=" + form(query) + "&copyright=false&mime_type=application%2Fepub%2Bzip")
    }

    static func libgenSearch(_ mirror: String, _ query: String) -> JavaURI {
        create(mirror + "/index.php?req=" + form(query) + "&res=25")
    }

    static func libgenDownload(_ mirror: String, _ md5: String) -> String {
        mirror + "/get.php?md5=" + md5
    }

    private static func stripPrefix(_ value: String, _ prefixes: String...) -> String {
        for prefix in prefixes where JavaString.hasPrefixIgnoringCase(value, prefix) {
            return JavaString.trim(JavaString.dropUTF16(value, prefix.utf16.count))
        }
        return value
    }

    static func doi(_ query: String) -> String? {
        var bare = Array(stripPrefix(query, "https://doi.org/", "http://doi.org/", "doi:").unicodeScalars)
        while let last = bare.last, last == "." || last == "," || last == ";" { bare.removeLast() }
        return matchesDoi(bare) ? String(String.UnicodeScalarView(bare)) : nil
    }

    /// `10\.[0-9]{4,9}/[^\s\p{Z}\p{Cntrl}]+` (Java: `\s` and `\p{Cntrl}` are ASCII-only), whole input.
    private static func matchesDoi(_ scalars: [Unicode.Scalar]) -> Bool {
        guard scalars.count >= 3, scalars[0] == "1", scalars[1] == "0", scalars[2] == "." else { return false }
        var index = 3
        while index < scalars.count, isAsciiDigit(scalars[index]) { index += 1 }
        guard (4...9).contains(index - 3), index < scalars.count, scalars[index] == "/" else { return false }
        let suffix = scalars[(index + 1)...]
        return !suffix.isEmpty && suffix.allSatisfy { scalar in
            let value = scalar.value
            return !(value == 0x20 || (value >= 0x09 && value <= 0x0D)) && value > 0x1F && value != 0x7F
                && !JavaChar.isSpaceChar(scalar)
        }
    }

    private static func isAsciiDigit(_ scalar: Unicode.Scalar) -> Bool { scalar.value >= 0x30 && scalar.value <= 0x39 }

    private static func isAsciiLetter(_ scalar: Unicode.Scalar) -> Bool {
        (scalar.value >= 0x41 && scalar.value <= 0x5A) || (scalar.value >= 0x61 && scalar.value <= 0x7A)
    }

    /// `(?:[0-9]{4}\.[0-9]{4,5}|[a-z][a-z.-]*/[0-9]{7})(?:v[1-9][0-9]*)?`, case-insensitive (ASCII), whole input.
    private static func matchesArxivId(_ id: String) -> Bool {
        let scalars = Array(id.unicodeScalars)
        var index = 0
        func digits(_ count: ClosedRange<Int>) -> Bool {
            let start = index
            while index < scalars.count, isAsciiDigit(scalars[index]), index - start < count.upperBound { index += 1 }
            return count.contains(index - start)
        }
        guard let first = scalars.first else { return false }
        if isAsciiDigit(first) {
            guard digits(4...4), index < scalars.count, scalars[index] == "." else { return false }
            index += 1
            guard digits(4...5) else { return false }
        } else if isAsciiLetter(first) {
            index = 1
            while index < scalars.count, isAsciiLetter(scalars[index]) || scalars[index] == "." || scalars[index] == "-" {
                index += 1
            }
            guard index < scalars.count, scalars[index] == "/" else { return false }
            index += 1
            guard digits(7...7) else { return false }
        } else {
            return false
        }
        if index == scalars.count { return true }
        guard scalars[index] == "v" || scalars[index] == "V" else { return false }
        index += 1
        guard index < scalars.count, scalars[index].value >= 0x31 && scalars[index].value <= 0x39 else { return false }
        index += 1
        while index < scalars.count, isAsciiDigit(scalars[index]) { index += 1 }
        return index == scalars.count
    }

    /// `10\.48550/arxiv\.(.+)` (case-insensitive, `.` excludes line terminators): the arXiv id of an arXiv DOI.
    private static func arxivDoiId(_ doi: String) -> String? {
        let prefix = "10.48550/arxiv."
        guard JavaString.hasPrefixIgnoringCase(doi, prefix) else { return nil }
        let id = JavaString.dropUTF16(doi, prefix.utf16.count)
        let terminators: Set<UInt32> = [0x0A, 0x0D, 0x85, 0x2028, 0x2029]
        guard !id.isEmpty, !id.unicodeScalars.contains(where: { terminators.contains($0.value) }) else { return nil }
        return id
    }

    static func papers(_ query: String, _ doi: String?) -> JavaURI {
        var id = stripPrefix(query, "arXiv:", "https://arxiv.org/abs/", "http://arxiv.org/abs/")
        if let doi, let arxiv = arxivDoiId(doi) { id = arxiv }
        if matchesArxivId(id) {
            return create(arxivAPI + "id_list=" + form(id) + "&max_results=1")
        }
        if let doi {
            return create(arxivAPI + "search_query=" + form("doi:" + doi) + "&max_results=1")
        }
        return create(arxivAPI + "search_query=" + form("all:" + query) + "&start=0&max_results=20")
    }

    /// Percent-encodes each DOI path segment, keeping the separating slashes.
    private static func doiPath(_ doi: String) throws -> String {
        var segments = ""
        for slice in doi.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false) {
            let segment = String(String.UnicodeScalarView(slice))
            if segment.isEmpty || segment == "." || segment == ".." {
                throw URISyntaxError("DOI is not a valid path identifier.")
            }
            if !segments.isEmpty { segments += "/" }
            segments += form(segment).replacingOccurrences(of: "+", with: "%20")
        }
        return segments
    }

    static func semanticScholar(_ doi: String) throws -> JavaURI {
        create("https://api.semanticscholar.org/graph/v1/paper/DOI:" + (try doiPath(doi))
            + "?fields=paperId,title,authors.name,year,externalIds,openAccessPdf")
    }

    static func sciHubPdf(_ doi: String) throws -> JavaURI {
        create("https://sci.bban.top/pdf/" + (try doiPath(doi)) + ".pdf")
    }

    static func crossrefDoi(_ doi: String) throws -> JavaURI {
        create("https://api.crossref.org/works/" + (try doiPath(doi)))
    }

    static func crossrefSearch(_ query: String) -> JavaURI {
        create("https://api.crossref.org/works?query.bibliographic=" + form(query) + "&rows=8&select=DOI,title,author,issued,publisher")
    }

    /// `String.equalsIgnoreCase` with ASCII candidates.
    private static func anyHost(_ host: String, _ hosts: [String]) -> Bool {
        hosts.contains { equalsIgnoreCase($0, host) }
    }

    private static func equalsIgnoreCase(_ ascii: String, _ value: String) -> Bool {
        JavaString.equalsIgnoreCase(ascii, value)
    }

    static func isLibgenHost(_ host: String?) -> Bool {
        guard let host else { return false }
        return anyHost(host, libgenHosts)
    }

    private static func allowedHost(_ host: String?, _ source: Source) -> Bool {
        guard let host else { return false }
        switch source {
        case .libgen: return anyHost(host, libgenHosts)
        case .sciHub: return anyHost(host, sciHubHosts)
        case .crossref: return anyHost(host, ["api.crossref.org"])
        case .gutenberg: return anyHost(host, ["gutenberg.org", "www.gutenberg.org", "gutendex.com", "www.gutendex.com"])
        case .arxiv: return anyHost(host, ["arxiv.org", "export.arxiv.org"])
        case .semanticScholar: return anyHost(host, ["api.semanticscholar.org"])
        }
    }

    static func allowedRedirect(_ uri: JavaURI?, _ source: Source) -> Bool {
        guard let uri, let scheme = uri.scheme else { return false }
        return equalsIgnoreCase("https", scheme) && uri.rawUserInfo == nil
            && (uri.port == -1 || uri.port == 443) && allowedHost(uri.host, source)
    }

    static func catalogDownload(_ raw: String?, _ source: Source) -> String? {
        guard let raw else { return nil }
        do {
            var uri = try JavaURI(raw)
            if let scheme = uri.scheme, equalsIgnoreCase("http", scheme), allowedHost(uri.host, source) {
                uri = try JavaURI("https:" + uri.rawSchemeSpecificPart)
            }
            guard allowedRedirect(uri, source), let path = uri.rawPath, !path.isEmpty else { return nil }
            return uri.toASCIIString()
        } catch {
            return nil
        }
    }

    /// The 32-hex md5 of a LibGen get.php URL on a known mirror, or nil for any other URL.
    static func libgenMd5(_ raw: String?) -> String? {
        guard let raw, let uri = try? JavaURI(raw) else { return nil }
        guard allowedRedirect(uri, .libgen), let path = uri.rawPath, JavaString.endsWith(path, "/get.php"),
              let query = uri.rawQuery else {
            return nil
        }
        // Java's split("&") drops trailing empty strings; empty parameters never match anyway.
        for parameter in query.unicodeScalars.split(separator: "&", omittingEmptySubsequences: false) {
            guard parameter.count == 36, parameter.starts(with: "md5=".unicodeScalars) else { continue }
            let value = parameter.dropFirst(4)
            if value.allSatisfy({ isHex($0) }) { return String(String.UnicodeScalarView(value)) }
        }
        return nil
    }

    static func isHex(_ scalar: Unicode.Scalar) -> Bool {
        isAsciiDigit(scalar) || (scalar.value >= 0x41 && scalar.value <= 0x46) || (scalar.value >= 0x61 && scalar.value <= 0x66)
    }

    public static func isLibgenDownload(_ raw: String?) -> Bool {
        libgenMd5(raw) != nil
    }

    /// Catalog files can live on publisher or CDN domains (LibGen resolves to cdn*.booksdl.lc).
    public static func isDownloadUrl(_ raw: String?, _ fileExtension: String) -> Bool {
        guard let raw, fileExtension == "epub" || fileExtension == "pdf", let uri = try? JavaURI(raw) else { return false }
        guard let scheme = uri.scheme, let path = uri.rawPath else { return false }
        return equalsIgnoreCase("https", scheme) && uri.host != nil && uri.rawUserInfo == nil
            && uri.port != 0 && uri.port <= 65535 && !path.isEmpty
    }
}
