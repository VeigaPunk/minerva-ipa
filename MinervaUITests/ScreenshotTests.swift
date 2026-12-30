import XCTest

/// Drives the fixture-backed app through every screen state and captures the README/CI screenshots.
final class ScreenshotTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testCaptureScreens() throws {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments = ["-MinervaUITestFixtures", "-MinervaFixturePause"]
        app.launch()

        let field = app.textFields["searchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 15), "search field never appeared")
        let title = app.element("stateTitle")
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "What would you like to read?")
        XCTAssertTrue(app.buttons["segmentBooks"].isSelected, "Books is the default category")
        Screenshots.capture("01-welcome", in: self)

        // Books: the fixture flows through the real parser; the first and second authors differ for this test.
        field.tap()
        field.typeText("middlemarch")
        app.buttons["searchButton"].tap()
        let firstCard = app.element("resultCard")
        XCTAssertTrue(firstCard.waitForExistence(timeout: 15), "books results never appeared")
        XCTAssertEqual(app.elements("resultCard").count, 5)
        XCTAssertEqual(app.element("resultsCount").label.lowercased(), "5 matches")
        XCTAssertEqual(firstCard.staticTexts.matching(identifier: "Middlemarch").count, 1, "creator repeated the title")
        XCTAssertTrue(app.elements("resultCard").element(boundBy: 1).staticTexts.element(boundBy: 1).label.hasPrefix("George Eliot"))
        XCTAssertEqual(app.buttons.matching(identifier: "downloadButton").count, 5)
        Screenshots.capture("02-books-results", in: self)

        // The fixture pauses after beginning its first progress step (DEBUG/test flag only). No expected failure
        // is needed for the two-second Android-parity toast: every screenshot still uses the actual app state.
        let observed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND label == %@", "Download started · Files › Minerva"),
            object: app.element("toast")
        )
        app.buttons.matching(identifier: "downloadButton").firstMatch.tap()
        XCTAssertEqual(XCTWaiter().wait(for: [observed], timeout: 12), .completed, "download toast was not observed")
        XCTAssertTrue(app.element("downloadProgress").waitForExistence(timeout: 10))
        Screenshots.capture("03-download-progress", in: self)

        let share = app.buttons["downloadShare"]
        XCTAssertTrue(share.waitForExistence(timeout: 45), "download never finished")
        XCTAssertFalse(app.element("downloadProgress").exists)
        Screenshots.capture("04-download-finished", in: self)
        share.tap()
        XCTAssertTrue(app.element("ActivityListView").waitForExistence(timeout: 10),
                      "the system Share sheet did not open")
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 15))
        Screenshots.capture("05-share-sheet", in: self)
        app.buttons["Close"].tap()
        let dismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: app.element("ActivityListView")
        )
        XCTAssertEqual(XCTWaiter().wait(for: [dismissed], timeout: 5), .completed)

        app.buttons["clearButton"].tap()
        XCTAssertFalse(app.buttons["clearButton"].exists)
        XCTAssertTrue(app.buttons["openDownloads"].waitForExistence(timeout: 5))
        XCTAssertTrue(title.waitFor(label: "What would you like to read?", timeout: 5))
        XCTAssertEqual(app.elements("resultCard").count, 0)
        field.typeText("attention is all you need")
        app.buttons["segmentPapers"].tap()
        XCTAssertTrue(app.buttons["segmentPapers"].isSelected)
        app.buttons["searchButton"].tap()
        XCTAssertTrue(app.staticTexts["Attention Is All You Need"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.elements("resultCard").count, 4)
        XCTAssertEqual(app.element("resultsCount").label.lowercased(), "4 matches")
        XCTAssertTrue(app.staticTexts["Sci-Hub · 2017 · PDF"].exists)
        Screenshots.capture("06-papers-results", in: self)
        app.buttons.matching(identifier: "downloadButton").firstMatch.tap()
        XCTAssertTrue(app.buttons["downloadOpen"].waitForExistence(timeout: 45), "a finished PDF offers Open")

        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(field.exists)
        XCTAssertTrue(app.staticTexts["Find a book. Read a paper."].exists, "landscape dropped the tagline again")
        XCTAssertGreaterThan(app.elements("resultCard").count, 0)
        Screenshots.capture("07-landscape", in: self)
    }

    @MainActor
    func testActionableFailureAndEmptyStates() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        let advice = "If this keeps happening, try another network; mirrors can be blocked by a network or region."
        // Android's message for the Gutenberg fallback stays verbatim; each LibGen mirror's own failure is listed
        // beneath it in mirror order, so a block (HTTP 403) reads differently from a timeout or an outage.
        let failures = [
            ("timeout", "The catalog took too long to respond. Try again.",
             "libgen.li timed out; libgen.bz timed out; libgen.vg timed out"),
            ("unreachable", "Could not reach the catalog. Check your connection and try again.",
             "libgen.li could not be reached; libgen.bz could not be reached; libgen.vg could not be reached"),
            ("blocked", "Could not reach the catalog. Check your connection and try again.",
             "libgen.li answered HTTP 403; libgen.bz answered HTTP 403; libgen.vg answered HTTP 403"),
        ]
        for failure in failures {
            let hint = "LibGen mirrors: " + failure.2 + ". " + advice
            app.launchArguments = ["-MinervaUITestFixtures", "-MinervaFixtureOutcome=\(failure.0)"]
            app.launch()
            search(app, "middlemarch")
            XCTAssertTrue(app.element("stateTitle").waitFor(label: "Search didn’t finish", timeout: 10))
            XCTAssertEqual(app.element("stateBody").label, failure.1)
            XCTAssertEqual(app.element("stateHint").label, hint)
            XCTAssertTrue(app.buttons["retryButton"].isHittable)
            Screenshots.capture("state-\(failure.0)", in: self)
            app.buttons["retryButton"].tap()
            XCTAssertTrue(app.element("stateBody").waitFor(label: "Searching LibGen…", timeout: 5),
                          "Try again did not start a new search")
            XCTAssertTrue(app.element("stateBody").waitFor(label: failure.1, timeout: 20),
                          "the retried search did not resolve")
            XCTAssertEqual(app.element("stateHint").label, hint)
            app.terminate()
        }

        app.launchArguments = ["-MinervaUITestFixtures", "-MinervaFixtureOutcome=empty", "-MinervaFixtureQuick"]
        app.launch()
        search(app, "no such book")
        XCTAssertTrue(app.element("stateTitle").waitFor(label: "Nothing found", timeout: 10))
        XCTAssertTrue(app.element("stateBody").label.contains("Try a surname or a shorter title."))
        XCTAssertFalse(app.element("stateHint").exists)
        Screenshots.capture("state-empty", in: self)
        // Searching again replaces the panel with Loading, and the finished search must replace Loading again.
        app.buttons["searchButton"].tap()
        XCTAssertTrue(app.element("stateBody").waitFor(label: "Searching LibGen…", timeout: 5),
                      "searching again did not start a new search")
        XCTAssertTrue(app.element("stateBody").waitFor(
            label: "No LibGen or Gutenberg EPUB/PDF matched “no such book”. Try a surname or a shorter title.",
            timeout: 20), "the panel stayed on Searching… after the search finished")
        // Title and body render together; XCTest polls predicates about once a second, so read the title directly.
        XCTAssertEqual(app.element("stateTitle").label, "Nothing found")
    }

    @MainActor
    func testAccessibilityTextSize() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-MinervaUITestFixtures", "-MinervaFixtureQuick"]
        app.launchEnvironment["MINERVA_DYNAMIC_TYPE"] = "UICTContentSizeCategoryAX2"
        app.launch()
        let field = app.textFields["searchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(field.frame.height, 56)
        XCTAssertLessThan(field.frame.height, 180, "large text must not turn the search bar into a blank panel")
        XCTAssertTrue(app.buttons["segmentBooks"].isHittable)
        XCTAssertTrue(app.buttons["searchButton"].isHittable)
        Screenshots.capture("08-large-type-welcome", in: self)
        search(app, "middlemarch")
        XCTAssertTrue(app.element("resultCard").waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons.matching(identifier: "downloadButton").firstMatch.isHittable)
        Screenshots.capture("09-large-type-results", in: self)
    }

    @MainActor
    func testAccessibilityLandscapeResultsRemainHittable() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments = ["-MinervaUITestFixtures", "-MinervaFixtureQuick"]
        app.launchEnvironment["MINERVA_DYNAMIC_TYPE"] = "UICTContentSizeCategoryAX2"
        app.launch()
        let field = app.textFields["searchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("middlemarch")
        let searchButton = app.buttons["searchButton"]
        if searchButton.isHittable {
            searchButton.tap()
        } else {
            field.typeText("\n")
        }

        let card = app.element("resultCard")
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        let download = card.buttons["downloadButton"]
        let viewport = app.frame
        for _ in 0..<16 where !card.isHittable || !download.isHittable {
            if card.frame.maxY < viewport.midY {
                app.swipeDown(velocity: .slow)
            } else {
                app.swipeUp(velocity: .slow)
            }
        }
        XCTAssertTrue(card.isHittable)
        XCTAssertTrue(download.isHittable)
    }

    /// Portrait scrolls the list alone and compact landscape the whole page: turning the phone keeps the same card on top.
    @MainActor
    func testTurningThePhoneKeepsTheListPosition() throws {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments = ["-MinervaUITestFixtures", "-MinervaFixtureQuick"]
        app.launchEnvironment["MINERVA_DYNAMIC_TYPE"] = "UICTContentSizeCategoryAX2"
        app.launch()
        search(app, "middlemarch")
        let first = app.elements("resultCard").element(boundBy: 0)
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        // At this text size the search bar reaches the middle of the screen, so drag inside the list below it.
        for _ in 0..<12 where first.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.88))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)))
        }
        XCTAssertFalse(first.isHittable, "the first card did not scroll away")
        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 2)
        XCTAssertLessThan(first.frame.minY, 0, "turning to landscape went back to the first card")
        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 2)
        XCTAssertFalse(first.isHittable, "turning back to portrait went back to the first card")
    }

    @MainActor
    func testCancelDownloadFromProgressReturnsToDownloadWithoutFailure() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-MinervaUITestFixtures", "-MinervaFixtureQuick", "-MinervaFixturePause"]
        app.launch()
        search(app, "middlemarch")
        let card = app.element("resultCard")
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.buttons["downloadButton"].tap()
        let progress = card.descendants(matching: .any).matching(identifier: "downloadProgress").firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 10))
        progress.tap()

        XCTAssertTrue(card.buttons["downloadButton"].waitForExistence(timeout: 5))
        XCTAssertFalse(progress.exists)
        XCTAssertFalse(app.element("downloadFailureReason").exists)
        let toast = app.element("toast")
        if toast.exists {
            XCTAssertTrue(["Preparing download…", "Download started · Files › Minerva"].contains(toast.label))
        }
    }

    @MainActor
    private func search(_ app: XCUIApplication, _ term: String) {
        let field = app.textFields["searchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(term)
        app.buttons["searchButton"].tap()
    }
}

extension XCUIApplication {
    @MainActor
    func element(_ identifier: String) -> XCUIElement {
        descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor
    func elements(_ identifier: String) -> XCUIElementQuery {
        descendants(matching: .any).matching(identifier: identifier)
    }

    /// Empties the field with the keyboard.
    @MainActor
    func clear(_ field: XCUIElement) {
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let current = field.value as? String ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2))
    }
}

extension XCUIElement {
    @MainActor
    func waitFor(label: String, timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "exists == true AND label == %@", label)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: self)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }
}

/// Saves each screenshot as an attachment and, when `MINERVA_SCREENSHOT_DIR` is set, as `<name>.png` there.
enum Screenshots {
    @MainActor
    static func capture(_ name: String, in testCase: XCTestCase) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        testCase.add(attachment)

        guard let directory = ProcessInfo.processInfo.environment["MINERVA_SCREENSHOT_DIR"], !directory.isEmpty else {
            return
        }
        let folder = URL(fileURLWithPath: directory, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try screenshot.pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"))
        } catch {
            XCTFail("Could not write \(name).png to \(directory): \(error)")
        }
    }
}
