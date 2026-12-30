import MinervaCore
import UIKit

/// Port of res/values/strings.xml. Android-only wording (Downloads, Download Manager) is adapted to the Files app.
enum Strings {
    static let appName = "Minerva"
    static let tagline = "Find a book. Read a paper."

    static let categoryBooks = "Books"
    static let categoryPapers = "Papers"

    static let searchHintBooks = "Title or author"
    static let searchHintPapers = "Topic, arXiv ID or DOI"
    static let searchAction = "Search"
    static let clearAction = "Clear search"
    static let sourceBooks = "LibGen first · Project Gutenberg fallback."
    static let sourcePapers = "Sci-Hub for DOIs · arXiv for topics."
    static let emptyQuery = "Type a title, author or topic first."

    static let howLabel = "How it works"

    static let welcomeTitle = "What would you like to read?"
    static let welcomeBody = "LibGen, Sci-Hub, Gutenberg and arXiv. No account needed."
    static let welcomeHintBooks = "Try “Middlemarch” or “Jane Austen”."
    static let welcomeHintPapers = "Try “diffusion models” or 1706.03762."

    static let loadingBooks = "Searching LibGen…"
    static let loadingPapers = "Searching Sci-Hub and arXiv…"

    static let emptyTitle = "Nothing found"

    static let errorTitle = "Search didn’t finish"
    static let queryTooLongTitle = "Search term too long"
    static let errorFallback = "Check your connection and try again."
    static let retry = "Try again"

    static let resultsLabel = "Results"

    /// Advice under a failed search: what each LibGen mirror answered (when they were tried), then the network tip
    /// for catalog and mirror failures. Android's message above it stays verbatim.
    static func errorHint(for message: String, mirrors: String?) -> String? {
        let advice = "If this keeps happening, try another network; mirrors can be blocked by a network or region."
        if let mirrors { return "LibGen mirrors: " + mirrors + ". " + advice }
        guard message.hasPrefix("The catalog") || message.hasPrefix("Could not reach the catalog") else { return nil }
        return advice
    }

    static let untitled = "Untitled"
    static let metaSeparator = " · "
    static let download = "Download"
    static let downloadPreparing = "Preparing download…"
    static let downloadStarted = "Download started · Files › Minerva"
    static let preparing = "Preparing…"
    static let open = "Open"
    /// iOS shows a PDF itself; an EPUB needs a reading app, chosen in the system sheet.
    static let openIn = "Open in…"
    static let openDownloads = "Open Downloads"

    @MainActor
    static var howBody: String {
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        return "Search, download a result, then open it here or from Files › On My \(device) › Minerva."
    }

    static func emptyBody(_ category: CatalogCategory, _ query: String) -> String {
        category == .books
            ? "No LibGen or Gutenberg EPUB/PDF matched “\(query)”. Try a surname or a shorter title."
            : "No Sci-Hub, arXiv, or open-access PDF matched “\(query)”. Try fewer words or a DOI."
    }

    static func resultsCount(_ count: Int) -> String {
        count == 1 ? "\(count) match" : "\(count) matches"
    }

    static func downloadRetryDescription(_ title: String) -> String {
        "Try downloading \(title) again"
    }

    static func downloadDescription(_ title: String) -> String {
        "Download \(title)"
    }

    static func cancelDownloadDescription(_ title: String) -> String {
        "Cancel download of \(title)"
    }

    static func downloadFinished(_ name: String) -> String {
        "\(name) downloaded, ready to open"
    }
}

/// `Category` alone is ambiguous on Darwin: the Objective-C runtime also exports a `Category` type.
typealias CatalogCategory = MinervaCore.Category
