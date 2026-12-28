import XCTest

/// Non-gating smoke test against the real catalogs. Runs only with `MINERVA_LIVE=1`; no fixtures.
/// Searches and downloads one book (LibGen key resolution + CDN) and one paper (Sci-Hub) for real.
final class LiveSmokeTests: XCTestCase {
    private static let welcomeTitle = "What would you like to read?"
    private static let finishedDownload = NSPredicate(format: "identifier IN {'downloadOpen', 'downloadShare'}")

    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["MINERVA_LIVE"] == "1" else {
            throw XCTSkip("Live catalog smoke test runs only with MINERVA_LIVE=1.")
        }
        // Every stage is attempted and recorded, even when an earlier catalog is down.
        continueAfterFailure = true
    }

    @MainActor
    func testLiveBooksAndPapers() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launch()
        let field = app.textFields["searchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 15))

        field.tap()
        field.typeText("middlemarch")
        app.buttons["searchButton"].tap()
        let books = waitForOutcome(app, timeout: 45)
        Screenshots.capture("live-books", in: self)
        XCTAssertNotNil(books, "Books search showed neither results nor a state title within 45 s")
        if books == "results" {
            download(app, "live-books-download", timeout: 150)
        }

        // Clear (resets to welcome), switch to Papers, search a DOI.
        app.clear(field)
        app.buttons["segmentPapers"].tap()
        field.typeText("10.1038/nature14539")
        app.buttons["searchButton"].tap()
        let papers = waitForOutcome(app, timeout: 45)
        Screenshots.capture("live-papers", in: self)
        XCTAssertNotNil(papers, "Papers search showed neither results nor a state title within 45 s")
        if papers == "results" {
            download(app, "live-papers-download", timeout: 150)
        }
    }

    /// Taps the first Download and waits for its Open button: the file really arrived in Documents.
    @MainActor
    private func download(_ app: XCUIApplication, _ name: String, timeout: TimeInterval) {
        app.buttons.matching(identifier: "downloadButton").firstMatch.tap()
        let finished = app.buttons.matching(Self.finishedDownload).firstMatch.waitForExistence(timeout: timeout)
        Screenshots.capture(name, in: self)
        XCTAssertTrue(finished, "\(name): the download did not finish within \(Int(timeout)) s")
    }

    /// "results" once a card shows, or the state title once a non-welcome state (empty/error) shows; nil on timeout.
    @MainActor
    private func waitForOutcome(_ app: XCUIApplication, timeout: TimeInterval) -> String? {
        let card = app.element("resultCard")
        let title = app.element("stateTitle")
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if card.exists { return "results" }
            if title.exists && title.label != Self.welcomeTitle { return title.label }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return nil
    }
}
