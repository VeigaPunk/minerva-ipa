import XCTest

/// Non-gating smoke test against the real catalogs. Runs only with `MINERVA_LIVE=1`; no fixtures.
final class LiveSmokeTests: XCTestCase {
    private static let welcomeTitle = "What would you like to read?"

    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["MINERVA_LIVE"] == "1" else {
            throw XCTSkip("Live catalog smoke test runs only with MINERVA_LIVE=1.")
        }
        continueAfterFailure = false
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

        // Clear (resets to welcome), switch to Papers, search a DOI.
        app.clear(field)
        app.buttons["segmentPapers"].tap()
        field.typeText("10.1038/nature14539")
        app.buttons["searchButton"].tap()
        let papers = waitForOutcome(app, timeout: 45)
        Screenshots.capture("live-papers", in: self)
        XCTAssertNotNil(papers, "Papers search showed neither results nor a state title within 45 s")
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
