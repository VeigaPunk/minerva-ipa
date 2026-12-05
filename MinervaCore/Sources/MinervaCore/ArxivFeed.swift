import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Port of `com.minervaapk.data.ArxivFeed`: namespace-aware Atom reading with the pull parser's depth rules.
enum ArxivFeed {
    static let atom = "http://www.w3.org/2005/Atom"

    static func publishedYear(_ date: String) -> String {
        let scalars = Array(date.unicodeScalars.prefix(4))
        guard scalars.count == 4, scalars.allSatisfy({ $0.value >= 0x30 && $0.value <= 0x39 }) else { return "arXiv" }
        return String(String.UnicodeScalarView(scalars))
    }

    static func read(_ data: Data) throws -> [Work] {
        // The pull parser rejects any document type declaration (DOCDECL); XMLParser has no event for a bare one.
        if hasDoctype(data) { throw MalformedResponse("Unexpected document type") }
        let reader = FeedReader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = false
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        let parsed = parser.parse()
        if let failure = reader.failure { throw failure }
        if !parsed { throw MalformedResponse("Malformed feed") }
        if !reader.feed { throw MalformedResponse("Expected Atom feed") }
        return reader.works
    }

    /// True when the prolog (before the root element) carries `<!DOCTYPE`.
    static func hasDoctype(_ data: Data) -> Bool {
        let text: String
        if data.starts(with: [0xFE, 0xFF]) || data.starts(with: [0xFF, 0xFE]) {
            text = String(data: data, encoding: .utf16) ?? ""
        } else {
            text = String(decoding: data, as: UTF8.self)
        }
        let scalars = Array(text.unicodeScalars)
        func starts(_ index: Int, _ token: String) -> Bool { scalars[index...].starts(with: token.unicodeScalars) }
        func skip(from index: Int, past token: String) -> Int? {
            var cursor = index
            while cursor < scalars.count {
                if starts(cursor, token) { return cursor + token.unicodeScalars.count }
                cursor += 1
            }
            return nil
        }
        var index = 0
        while index < scalars.count {
            if scalars[index] != "<" {
                index += 1
            } else if starts(index, "<?") {
                guard let end = skip(from: index + 2, past: "?>") else { return false }
                index = end
            } else if starts(index, "<!--") {
                guard let end = skip(from: index + 4, past: "-->") else { return false }
                index = end
            } else {
                return starts(index, "<!DOCTYPE")
            }
        }
        return false
    }

    private final class Entry {
        var id = ""
        var title = ""
        var year = "arXiv"
        var pdf: String?
        var authors = ""
    }

    /// Field that `nextText()` is reading: text must end at the element's own end tag.
    private enum Field { case id, title, published, name }

    private final class FeedReader: NSObject, XMLParserDelegate {
        var works: [Work] = []
        var feed = false
        var failure: Error?
        private var author = false
        private var entry: Entry?
        private var depth = 0
        private var capture: Field?
        private var text = ""

        private func fail(_ parser: XMLParser, _ reason: String) {
            if failure == nil { failure = MalformedResponse(reason) }
            parser.abortParsing()
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes: [String: String] = [:]) {
            depth += 1
            // nextText() throws when an element starts inside the text it is reading.
            if capture != nil { return fail(parser, "Expected text, found a start tag") }
            guard namespaceURI == ArxivFeed.atom else { return }
            if depth == 1 && elementName == "feed" {
                feed = true
            } else if feed && depth == 2 && elementName == "entry" {
                entry = Entry()
            } else if let entry, depth == 3 {
                switch elementName {
                case "id": startText(.id)
                case "title": startText(.title)
                case "published": startText(.published)
                case "author": author = true
                case "link":
                    if let type = attribute(attributes, "type"), JavaString.equalsIgnoreCase("application/pdf", type),
                       let pdf = CatalogUrls.catalogDownload(attribute(attributes, "href"), .arxiv) {
                        entry.pdf = pdf
                    }
                default: break
                }
            } else if entry != nil && author && depth == 4 && elementName == "name" {
                startText(.name)
            }
        }

        /// `getAttributeValue(null, name)`: any namespace, matched on the local name.
        private func attribute(_ attributes: [String: String], _ name: String) -> String? {
            if let value = attributes[name] { return value }
            let key = attributes.keys.sorted().first { $0.split(separator: ":").last.map(String.init) == name }
            return key.flatMap { attributes[$0] }
        }

        private func startText(_ field: Field) {
            capture = field
            text = ""
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if capture != nil { text += string }
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if capture != nil { text += String(decoding: CDATABlock, as: UTF8.self) }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            defer { depth -= 1 }
            if let field = capture {
                capture = nil
                finishText(field, text)
                return
            }
            guard namespaceURI == ArxivFeed.atom else { return }
            if depth == 3 && elementName == "author" {
                author = false
            } else if depth == 2 && elementName == "entry", let current = entry {
                // arXiv can return an Atom error entry with HTTP 200. This is not a DOI miss.
                if current.title == "Error" && current.id.contains("/api/errors") {
                    return fail(parser, "arXiv rejected the query")
                }
                if works.count < 20 && !current.id.isEmpty && !current.title.isEmpty, let pdf = current.pdf {
                    works.append(Work(id: current.id, title: current.title, creator: current.authors, detail: current.year,
                                      downloadUrl: pdf, fileExtension: "pdf"))
                }
                entry = nil
                author = false
            }
        }

        private func finishText(_ field: Field, _ value: String) {
            guard let entry else { return }
            switch field {
            case .id: entry.id = JavaString.trim(value)
            case .title: entry.title = DisplayText.clean(value)
            case .published: entry.year = ArxivFeed.publishedYear(JavaString.trim(value))
            case .name:
                let name = DisplayText.clean(value)
                if !name.isEmpty {
                    if !entry.authors.isEmpty { entry.authors += ", " }
                    entry.authors += name
                }
            }
        }

        // Any declaration means a DTD reached the parser; the pull parser refuses those outright.
        func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
            fail(parser, "Unexpected document type")
        }

        func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?) {
            fail(parser, "Unexpected document type")
        }

        func parser(_ parser: XMLParser, foundElementDeclarationWithName elementName: String, model: String) {
            fail(parser, "Unexpected document type")
        }

        func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
            if failure == nil { failure = MalformedResponse(parseError.localizedDescription) }
        }
    }
}
