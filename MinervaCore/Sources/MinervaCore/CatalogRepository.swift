import Foundation

/// Port of `com.minervaapk.data.CatalogRepository`. Java's single-thread executor, generation counter and
/// connection interrupts become Swift Task cancellation: the caller cancels the Task of a superseded search,
/// and a cancelled search never returns works or a SearchError.
public final class CatalogRepository: Sendable {
    static let noOpenPdf = "No open-access PDF was found for this DOI."
    static let responseLimit = 2 * 1024 * 1024
    private static let paperLimit = 8
    public static let appAgent = "MinervaIPA/1.3.1 (+https://github.com/VeigaPunk/minerva-app)"
    /// Byte-identical to the APK's BROWSER_AGENT.
    public static let browserAgent = "Mozilla/5.0 (Linux; Android 14; Pixel 7) AppleWebKit/537.36 "
        + "(KHTML, like Gecko) Chrome/130.0 Mobile Safari/537.36"

    static let tookTooLong = "The catalog took too long to respond. Try again."
    static let unreadable = "The catalog returned an unreadable response. Try again later."
    static let unreachable = "Could not reach the catalog. Check your connection and try again."
    static let tooLarge = "The catalog response was too large. Try a more specific search."
    /// Every LibGen mirror failed and the Gutenberg fallback answered without a match: not a real "nothing found".
    static let libgenDown = "LibGen could not be searched, and Project Gutenberg had no EPUB/PDF match. Try again."

    private let transport: HTTPTransport

    public init(transport: HTTPTransport) {
        self.transport = transport
    }

    /// Throws CancellationError if the calling Task is cancelled (never delivers a stale result), else SearchError.
    public func search(_ category: Category, _ query: String) async throws -> [Work] {
        let works: [Work]
        do {
            let term = try CatalogRepository.queryText(query)
            switch category {
            case .books: works = try await books(term)
            case .papers: works = try await papers(term)
            }
        } catch {
            try Task.checkCancellation()
            if error is CancellationError { throw error }
            if let notice = error as? SearchError { throw notice }
            throw SearchError(message: CatalogRepository.message(for: error))
        }
        try Task.checkCancellation()
        return works
    }

    /// `runSearch`'s mapping from a failure to the text the user sees.
    static func message(for error: Error) -> String {
        switch error {
        case let notice as SearchError: return notice.message
        case TransportError.timedOut: return tookTooLong
        case TransportError.unreachable: return unreachable
        case CatalogLimitError.tooLarge: return tooLarge
        case let failure as StatusError:
            return failure.status == 429
                ? "The catalog is receiving too many requests. Try again later."
                : "The catalog could not complete the search (HTTP \(failure.status))."
        default: return unreadable
        }
    }

    static func queryText(_ query: String) throws -> String {
        var scalars = Substring(query).unicodeScalars[...]
        while let first = scalars.first, isSpace(first) { scalars = scalars.dropFirst() }
        while let last = scalars.last, isSpace(last) { scalars = scalars.dropLast() }
        if scalars.isEmpty { throw SearchError(message: "Enter a search term.") }
        let units = scalars.reduce(0) { $0 + UTF16.width($1) }
        if units > 1024 || scalars.count > 512 {
            throw SearchError(message: "Use a search term of 512 characters or fewer.",
                              notice: .queryTooLong, retryable: false)
        }
        return String(String.UnicodeScalarView(scalars))
    }

    private static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        JavaChar.isWhitespace(scalar) || JavaChar.isSpaceChar(scalar)
    }

    /// LibGen mirrors first; a mirror that fails or has no EPUB/PDF rows falls through to the next, then Gutenberg.
    /// Each mirror's failure is kept, in order, so a failed or empty fallback can still say why LibGen was skipped.
    private func books(_ term: String) async throws -> [Work] {
        var failures: [MirrorFailure] = []
        for mirror in CatalogUrls.libgenMirrors {
            do {
                let found = try await fetch(CatalogUrls.libgenSearch(mirror, term), .libgen) { try LibgenHtml.read($0, mirror) }
                if !found.isEmpty { return found }
            } catch {
                try rethrowIfCancelled(error)
                failures.append(MirrorFailure(host: URL(string: mirror)?.host ?? mirror, reason: .init(error)))
            }
        }
        let works: [Work]
        do {
            works = try await fetch(CatalogUrls.books(term), .gutenberg, CatalogJson.books)
        } catch {
            try rethrowIfCancelled(error)
            throw SearchError(message: CatalogRepository.message(for: error), mirrorFailures: failures)
        }
        if works.isEmpty && failures.count == CatalogUrls.libgenMirrors.count {
            throw SearchError(message: CatalogRepository.libgenDown, mirrorFailures: failures)
        }
        return works
    }

    /// Sci-Hub first (Crossref supplies metadata), then arXiv, then Semantic Scholar for DOIs.
    private func papers(_ term: String) async throws -> [Work] {
        if let doi = CatalogUrls.doi(term) {
            let sciHub = try? CatalogUrls.sciHubPdf(doi)
            if let sciHub, try await hasPdf(sciHub) {
                let pdfUrl = sciHub.toASCIIString()
                do {
                    let found = try await fetch(try CatalogUrls.crossrefDoi(doi), .crossref) {
                        try CatalogJson.crossrefDoi($0, doi, pdfUrl)
                    }
                    if !found.isEmpty { return found }
                } catch {
                    try rethrowIfCancelled(error)
                }
                return [Work(id: doi, title: doi, creator: "", detail: "Sci-Hub", downloadUrl: pdfUrl, fileExtension: "pdf")]
            }
            var works = try await fetch(CatalogUrls.papers(term, doi), .arxiv, ArxivFeed.read)
            if works.isEmpty {
                works = try await fetch(try CatalogUrls.semanticScholar(doi), .semanticScholar, CatalogJson.semanticScholar)
                // Semantic Scholar's open-access link can be a publisher landing page, not a PDF.
                guard let work = works.first, try await readsPdf(work.downloadUrl) else {
                    throw SearchError(message: CatalogRepository.noOpenPdf, notice: .noOpenPdf, retryable: false)
                }
            }
            return works
        }
        let candidates: [Work]
        do {
            candidates = try await fetch(CatalogUrls.crossrefSearch(term), .crossref, CatalogJson.crossrefSearch)
        } catch {
            try rethrowIfCancelled(error)
            candidates = []
        }
        var hits: [Work] = []
        hits.reserveCapacity(min(candidates.count, CatalogRepository.paperLimit))
        for candidate in candidates {
            if hits.count == CatalogRepository.paperLimit { break }
            guard let pdf = try? JavaURI(candidate.downloadUrl) else { continue }
            if try await hasPdf(pdf) { hits.append(candidate) }
        }
        if !hits.isEmpty { return hits }
        return try await fetch(CatalogUrls.papers(term, nil), .arxiv, ArxivFeed.read)
    }

    /// Fallback steps swallow provider failures, but never a cancellation or a superseded search.
    private func rethrowIfCancelled(_ failure: Error) throws {
        if failure is CancellationError { throw failure }
        try Task.checkCancellation()
    }

    /// `configure()`: Accept, User-Agent and the read timeout per source.
    private static func headers(_ source: CatalogUrls.Source) -> (headers: [String: String], timeout: TimeInterval) {
        let accept: String
        var agent = appAgent
        var timeout: TimeInterval = 30
        switch source {
        case .libgen:
            accept = "text/html"
            agent = browserAgent
            timeout = 20
        case .sciHub:
            accept = "application/pdf"
            agent = browserAgent
            timeout = 20
        case .crossref:
            accept = "application/json"
            timeout = 20
        case .arxiv:
            accept = "application/atom+xml"
        case .gutenberg, .semanticScholar:
            accept = "application/json"
        }
        return (["Accept": accept, "User-Agent": agent], timeout)
    }

    private static func isRedirect(_ status: Int) -> Bool {
        status == 301 || status == 302 || status == 303 || status == 307 || status == 308
    }

    /// Probes a Sci-Hub PDF URL without reading its body. Provider failures are a miss; cancellation is rethrown.
    private func hasPdf(_ start: JavaURI) async throws -> Bool {
        var uri = start
        do {
            var redirects = 0
            while true {
                try Task.checkCancellation()
                if !CatalogUrls.allowedRedirect(uri, .sciHub) { return false }
                let response = try await transport.open(uri, headers: CatalogRepository.headers(.sciHub).headers, timeout: 12)
                defer { response.close() }
                try Task.checkCancellation()
                let status = response.status
                if CatalogRepository.isRedirect(status) {
                    guard redirects != 3, let location = response.header("Location"), !location.isEmpty else { return false }
                    uri = try uri.resolve(location)
                    redirects += 1
                    continue
                }
                guard status == 200 || status == 206, let type = response.contentType else { return false }
                return JavaString.startsWith(JavaString.trim(type).lowercased(), "application/pdf")
            }
        } catch {
            try rethrowIfCancelled(error)
        }
        return false
    }

    /// Port of `PdfProbe`: whether a link really serves a PDF, before anything is saved under a .pdf name. A ranged
    /// GET reads at most a kilobyte, where PDF readers accept the header; HTTPS redirects are followed as the
    /// download would. Provider failures are "no"; cancellation is rethrown.
    func servesPdf(_ link: String) async throws -> Bool {
        do {
            return try await readsPdf(link)
        } catch {
            try rethrowIfCancelled(error)
            return false
        }
    }

    /// `servesPdf`, but a server that could not be asked (offline, timed out, busy) is an error to try again, not a "no".
    private func readsPdf(_ link: String) async throws -> Bool {
        guard var uri = try? JavaURI(link) else { return false }
        for _ in 0...5 {
            try Task.checkCancellation()
            guard let scheme = uri.scheme, JavaString.equalsIgnoreCase("https", scheme), uri.host != nil else { return false }
            // The downloader sends the same agent, so the server answers the probe as it will the download.
            let response = try await transport.open(
                uri, headers: ["Range": "bytes=0-1023", "User-Agent": CatalogRepository.browserAgent], timeout: 15)
            defer { response.close() }
            if CatalogRepository.isRedirect(response.status) {
                guard let location = response.header("Location"), !location.isEmpty,
                      let next = try? uri.resolve(location) else { return false }
                uri = next
                continue
            }
            if response.status == 429 || response.status >= 500 { throw StatusError(status: response.status) }
            guard response.status == 200 || response.status == 206 else { return false }
            return try await response.head(limit: 1024).range(of: Data("%PDF-".utf8)) != nil
        }
        return false
    }

    private func fetch(_ start: JavaURI, _ source: CatalogUrls.Source, _ parse: (Data) throws -> [Work]) async throws -> [Work] {
        var uri = start
        let (headers, timeout) = CatalogRepository.headers(source)
        var redirects = 0
        while true {
            try Task.checkCancellation()
            if !CatalogUrls.allowedRedirect(uri, source) {
                throw SearchError(message: "The catalog supplied an untrusted redirect.")
            }
            let response = try await transport.open(uri, headers: headers, timeout: timeout)
            defer { response.close() }
            try Task.checkCancellation()
            let status = response.status
            if CatalogRepository.isRedirect(status) {
                guard redirects != 4, let location = response.header("Location"), !location.isEmpty else {
                    throw SearchError(message: "The catalog could not finish its redirect.")
                }
                do {
                    uri = try uri.resolve(location)
                } catch {
                    throw SearchError(message: "The catalog supplied an invalid redirect.")
                }
                redirects += 1
                continue
            }
            if status == 404 && source == .semanticScholar {
                throw SearchError(message: CatalogRepository.noOpenPdf, notice: .noOpenPdf, retryable: false)
            }
            if status != 200 { throw StatusError(status: status) }
            if response.expectedContentLength > Int64(CatalogRepository.responseLimit) {
                throw SearchError(message: CatalogRepository.tooLarge)
            }
            let body: Data
            do {
                // Java disconnects the active connection from the cancelling thread; closing it here unblocks the read.
                body = try await withTaskCancellationHandler {
                    try await response.body(limit: CatalogRepository.responseLimit)
                } onCancel: {
                    response.close()
                }
            } catch CatalogLimitError.tooLarge {
                throw SearchError(message: CatalogRepository.tooLarge)
            }
            try Task.checkCancellation()
            return try parse(body)
        }
    }
}
