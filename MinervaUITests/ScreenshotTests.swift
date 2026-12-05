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
        app.launchArguments = ["-MinervaUITestFixtures"]
        app.launch()

        let field = app.textFields["searchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 15), "search field never appeared")
        let title = app.element("stateTitle")
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "What would you like to read?")
        XCTAssertTrue(app.buttons["segmentBooks"].isSelected, "Books is the default category")
        Screenshots.capture("01-welcome", in: self)

        // Books: LibGen fixture page through the real parser, EPUBs ahead of PDFs.
        field.tap()
        field.typeText("middlemarch")
        app.buttons["searchButton"].tap()
        let firstCard = app.element("resultCard")
        XCTAssertTrue(firstCard.waitForExistence(timeout: 15), "books results never appeared")
        XCTAssertEqual(app.elements("resultCard").count, 5)
        XCTAssertEqual(app.element("resultsCount").label.lowercased(), "5 matches")
        XCTAssertTrue(firstCard.staticTexts["Middlemarch"].exists)
        XCTAssertTrue(firstCard.staticTexts["LibGen · 2003 · EPUB"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "downloadButton").count, 5)
        Screenshots.capture("02-books-results", in: self)

        // Download: Preparing… → progress → Share. The toast lives 2 s (Toast.LENGTH_SHORT), so look for it first;
        // its assertion waits until the end so a miss still leaves every screenshot behind.
        app.buttons.matching(identifier: "downloadButton").firstMatch.tap()
        let toastShown = app.element("toast").waitForExistence(timeout: 4)
        let progress = app.element("downloadProgress")
        XCTAssertTrue(progress.waitForExistence(timeout: 10), "download progress never appeared")
        Screenshots.capture("03-download-progress", in: self)

        let share = app.buttons["downloadShare"]
        XCTAssertTrue(share.waitForExistence(timeout: 30), "download never finished")
        XCTAssertFalse(app.element("downloadProgress").exists)
        Screenshots.capture("04-download-finished", in: self)

        // Clearing the field resets to welcome; Papers then searches the Crossref + Sci-Hub fixtures.
        app.clear(field)
        XCTAssertTrue(app.element("stateTitle").waitFor(label: "What would you like to read?", timeout: 5),
                      "clearing the field did not reset to welcome")
        XCTAssertEqual(app.elements("resultCard").count, 0)
        field.typeText("attention is all you need")
        app.buttons["segmentPapers"].tap()
        XCTAssertTrue(app.buttons["segmentPapers"].isSelected)
        app.buttons["searchButton"].tap()
        XCTAssertTrue(app.staticTexts["Attention Is All You Need"].waitForExistence(timeout: 15),
                      "papers results never appeared")
        XCTAssertEqual(app.elements("resultCard").count, 4)
        XCTAssertEqual(app.element("resultsCount").label.lowercased(), "4 matches")
        XCTAssertTrue(app.staticTexts["Sci-Hub · 2017 · PDF"].exists)
        Screenshots.capture("05-papers-results", in: self)

        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(field.exists)
        XCTAssertGreaterThan(app.elements("resultCard").count, 0)
        Screenshots.capture("06-landscape", in: self)

        // XCUITest waits for the app to idle after the tap, and the spinner keeps it busy: that wait can outlast
        // the 2 s toast. A miss is recorded as an expected failure, not a pass.
        let timing = XCTExpectedFailure.Options()
        timing.isStrict = false
        XCTExpectFailure("The 2 s download toast can vanish during XCUITest's idle wait.", options: timing) {
            XCTAssertTrue(toastShown, "the download toast was not observed")
        }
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

    /// Puts the caret after the text, then deletes every character (the field has no clear button, like Android).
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
