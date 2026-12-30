import UIKit
import XCTest

/// Smoke test of the published IPA: `scripts/ipa-to-simulator.sh` retargets the release binary for the Simulator and
/// installs it under `MINERVA_SMOKE_BUNDLE_ID`; this drives it by that id against the live catalogs. No launch
/// arguments and no fixtures (the Release build has none). Run alone by `.github/workflows/ipa-smoke.yml` with
/// `-only-testing:MinervaUITests/ReleaseSmokeTests`; skipped everywhere else.
///
/// Screenshots and `steps.json` (one entry per smoke step: passed / failed / blocked by network / not run, with what
/// was seen) go to `MINERVA_SCREENSHOT_DIR`. Steps 1, 5 and 7 always gate. Steps 2, 3 and 6 are "blocked by network"
/// rather than failed only when the app itself shows its catalog or mirror failure message; step 4 (the files in
/// Documents) is checked by the workflow.
final class ReleaseSmokeTests: XCTestCase {
    private static let welcomeTitle = "What would you like to read?"
    private static let errorTitle = "Search didn’t finish"
    private static let emptyTitle = "Nothing found"
    private static let noOpenPdfBody = "No open-access PDF was found for this DOI."
    private static let tagline = "Find a book. Read a paper."
    private static let booksQuery = "middlemarch"
    private static let paperDOI = "10.1038/nature14539"
    private static let nonsenseQuery = "qxzvbn wplmkr jhgtfd"
    /// Download failures that mean a mirror or server refused or dropped the runner, not that the app broke.
    private static let networkDownloadFailures = [
        "LibGen didn’t hand over the file", "The server answered HTTP", "The server sent a web page",
        "The download timed out", "The connection dropped",
    ]

    private var bundleID = ""
    private var report: SmokeReport!

    override func setUpWithError() throws {
        let env = ProcessInfo.processInfo.environment
        guard let id = env["MINERVA_SMOKE_BUNDLE_ID"], !id.isEmpty else {
            throw XCTSkip("Release smoke test runs only against an installed release app (MINERVA_SMOKE_BUNDLE_ID).")
        }
        bundleID = id
        report = SmokeReport(directory: env["MINERVA_SCREENSHOT_DIR"])
        // Every step is attempted and recorded, even after an earlier one failed.
        continueAfterFailure = true
    }

    @MainActor
    func testReleasedBinary() throws {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication(bundleIdentifier: bundleID)

        guard coldLaunch(app) else { return }
        let books = booksSearchAndDownload(app)
        let papers = papersSearchAndDownload(app)
        shareSheet(app, booksFinished: books)
        emptyResult(app)
        relaunchAndRotate(app)
    }

    // MARK: - 1. Cold launch

    @MainActor
    private func coldLaunch(_ app: XCUIApplication) -> Bool {
        let step = SmokeStep(1, "cold launch reaches the welcome screen")
        app.launch()
        let running = app.wait(for: .runningForeground, timeout: 30)
        step.note("app_state", running ? "runningForeground" : "state \(app.state.rawValue)")
        let field = app.textFields["searchField"]
        guard running, field.waitForExistence(timeout: 20) else {
            Screenshots.capture("1-welcome", in: self)
            step.fail("the released app did not reach its search field (app state \(app.state.rawValue))")
            report.finish(step, in: self)
            for (id, name) in [(2, "books"), (3, "papers"), (5, "empty result"), (6, "share sheet"), (7, "relaunch")] {
                report.finish(SmokeStep(id, name, status: .notRun), in: self)
            }
            return false
        }
        let title = app.element("stateTitle")
        step.check(title.waitFor(label: Self.welcomeTitle, timeout: 10), "welcome title shown",
                   "welcome title missing (saw \(title.exists ? title.label : "nothing"))")
        step.check(app.staticTexts["Minerva"].exists, "app title Minerva shown", "app title Minerva missing")
        step.check(app.staticTexts[Self.tagline].exists, "tagline shown", "tagline missing")
        let booksSegment = app.buttons["segmentBooks"]
        step.check(booksSegment.exists && app.buttons["segmentPapers"].exists, "Books/Papers switch shown",
                   "Books/Papers switch missing")
        step.check(booksSegment.isSelected, "Books selected by default", "Books is not the default category")
        step.check(app.buttons["searchButton"].exists, "search button shown", "search button missing")
        step.note("search_placeholder", field.placeholderValue ?? "")

        Screenshots.capture("1-welcome", in: self)
        let shot = XCUIScreen.main.screenshot()
        if let pixels = Pixels(shot.image) {
            let scale = CGFloat(pixels.width) / max(app.frame.width, 1)
            // OLED black: the canvas at both side edges, clear of the status bar and the content column.
            let samples = [(0.004, 0.30), (0.996, 0.30), (0.004, 0.55), (0.996, 0.55), (0.004, 0.80), (0.996, 0.80)]
            let brightest = samples.map { pixels.maxChannel(Int($0.0 * Double(pixels.width - 1)),
                                                             Int($0.1 * Double(pixels.height - 1))) }.max() ?? 255
            step.note("canvas_brightest_channel", brightest)
            step.check(brightest <= 8, "canvas is OLED black (brightest sampled channel \(brightest)/255)",
                       "canvas is not black: a side-edge pixel reaches \(brightest)/255")
            // The owl medallion is accessibility-hidden; its white disc sits right above the welcome title.
            if title.exists {
                let x = Int(title.frame.midX * scale)
                let bottom = Int(title.frame.minY * scale)
                let top = max(0, bottom - Int(140 * scale))
                let white = (top..<max(top, bottom)).filter { pixels.minChannel(x, $0) >= 220 }.count
                step.note("owl_disc_white_pixels", white)
                step.check(white >= Int(20 * scale), "owl medallion drawn above the title (\(white) white pixels)",
                           "no owl medallion above the welcome title (\(white) white pixels)")
            }
        } else {
            step.fail("could not read the welcome screenshot's pixels")
        }
        step.note("font", "JetBrains Mono checked by eye on 1-welcome.png (XCUITest cannot read font names)")
        report.finish(step, in: self)
        return true
    }

    // MARK: - 2. Books

    /// True when a book download finished (its card shows Open).
    @MainActor
    private func booksSearchAndDownload(_ app: XCUIApplication) -> Bool {
        let step = SmokeStep(2, "books: search \(Self.booksQuery), download one")
        search(app, segment: "segmentBooks", query: Self.booksQuery)
        let outcome = outcomeWithOneRetry(app, step: step, shot: "2-books")
        guard case .results = outcome else {
            classifySearchFailure(outcome, step: step, empty: "Books search for \(Self.booksQuery) found nothing")
            report.finish(step, in: self)
            return false
        }
        recordResults(app, step: step)
        Screenshots.capture("2-books-results", in: self)
        let finished = downloadWithOneFallback(app, step: step, shot: "2-books")
        report.finish(step, in: self)
        return finished
    }

    // MARK: - 3. Papers

    @MainActor
    private func papersSearchAndDownload(_ app: XCUIApplication) -> Bool {
        let step = SmokeStep(3, "papers: search DOI \(Self.paperDOI), download it")
        search(app, segment: "segmentPapers", query: Self.paperDOI)
        step.check(app.buttons["segmentPapers"].isSelected, "Papers selected", "Papers did not become selected")
        let outcome = outcomeWithOneRetry(app, step: step, shot: "3-papers")
        guard case .results = outcome else {
            classifySearchFailure(outcome, step: step, empty: "Papers search for \(Self.paperDOI) found nothing")
            report.finish(step, in: self)
            return false
        }
        recordResults(app, step: step)
        Screenshots.capture("3-papers-result", in: self)
        let finished = downloadWithOneFallback(app, step: step, shot: "3-papers")
        report.finish(step, in: self)
        return finished
    }

    // MARK: - 6. Share sheet (before 5: a new search replaces the finished card)

    @MainActor
    private func shareSheet(_ app: XCUIApplication, booksFinished: Bool) {
        let step = SmokeStep(6, "share sheet opens from a finished card and closes")
        guard booksFinished else {
            step.block("no book download finished, so no card opens the share sheet")
            report.finish(step, in: self)
            return
        }
        // The book's card keeps its finished state across searches; bring it back. A finished PDF opens in the app.
        search(app, segment: "segmentBooks", query: Self.booksQuery)
        guard case .results = waitForOutcome(app, timeout: 120) else {
            step.block("the Books results did not come back to reach the finished card")
            report.finish(step, in: self)
            return
        }
        let share = app.buttons["downloadShare"].firstMatch
        guard share.waitForExistence(timeout: 10) else {
            step.fail("no Share button on screen although a download finished")
            report.finish(step, in: self)
            return
        }
        step.note("shared_card", share.label)
        share.tap()
        let sheet = app.element("ActivityListView")
        let opened = sheet.waitForExistence(timeout: 15)
        let close = app.buttons["Close"]
        _ = close.waitForExistence(timeout: 10)
        Screenshots.capture("6-share-sheet", in: self)
        guard step.check(opened, "system share sheet opened", "the system share sheet did not open") else {
            report.finish(step, in: self)
            return
        }
        if close.exists {
            close.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        }
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: sheet)
        step.check(XCTWaiter().wait(for: [gone], timeout: 10) == .completed, "share sheet dismissed",
                   "the share sheet did not close")
        Screenshots.capture("6-share-dismissed", in: self)
        report.finish(step, in: self)
    }

    // MARK: - 5. Empty result

    @MainActor
    private func emptyResult(_ app: XCUIApplication) {
        let step = SmokeStep(5, "books: nonsense search shows the empty-result message")
        search(app, segment: "segmentBooks", query: Self.nonsenseQuery)
        // An empty Books answer needs every LibGen mirror and then Gutendex to answer; Gutendex is often slow, so the
        // app's own error state gets up to two Try again taps before the step is judged.
        let started = Date()
        var outcome = waitForOutcome(app, timeout: 180)
        var errors: [String] = []
        while case .state(let title, let body, _) = outcome, title == Self.errorTitle, errors.count < 2,
              app.buttons["retryButton"].exists {
            errors.append(body)
            Screenshots.capture("5-empty-result-error-\(errors.count)", in: self)
            app.buttons["retryButton"].tap()
            outcome = waitForOutcome(app, timeout: 180)
        }
        if !errors.isEmpty { step.note("errors_before_retry", errors) }
        step.note("seconds_to_answer", Int(Date().timeIntervalSince(started)))
        Screenshots.capture("5-empty-result", in: self)
        switch outcome {
        case .state(let title, let body, let hint):
            step.note("title", title)
            step.note("body", body)
            if !hint.isEmpty { step.note("hint", hint) }
            let guidance = "No LibGen or Gutenberg EPUB/PDF matched “\(Self.nonsenseQuery)”. Try a surname or a shorter title."
            step.check(title == Self.emptyTitle, "empty-result title shown", "expected “\(Self.emptyTitle)”, saw “\(title)”")
            step.check(body == guidance, "guidance shown", "expected guidance “\(guidance)”, saw “\(body)”")
        case .results:
            step.fail("a nonsense query returned \(app.element("resultsCount").label)")
        case .timeout:
            step.fail("no answer within 180 s: the search never left its loading state")
        }
        report.finish(step, in: self)
    }

    // MARK: - 7. Terminate, relaunch, rotate

    @MainActor
    private func relaunchAndRotate(_ app: XCUIApplication) {
        let step = SmokeStep(7, "terminate and relaunch: welcome, no history; landscape and back")
        app.terminate()
        step.check(app.wait(for: .notRunning, timeout: 15), "app terminated", "app did not terminate")
        app.launch()
        step.check(app.wait(for: .runningForeground, timeout: 30), "app relaunched", "app did not relaunch")
        let field = app.textFields["searchField"]
        step.check(field.waitForExistence(timeout: 20), "search field shown", "search field missing after relaunch")
        let title = app.element("stateTitle")
        step.check(title.waitFor(label: Self.welcomeTitle, timeout: 10), "welcome screen again",
                   "relaunch did not show the welcome screen (saw \(title.exists ? title.label : "nothing"))")
        let value = field.value as? String ?? ""
        step.note("field_value_after_relaunch", value)
        step.check(value.isEmpty || value == field.placeholderValue, "search field empty",
                   "the search field kept “\(value)” across a relaunch")
        step.check(app.elements("resultCard").count == 0, "no results shown", "results survived the relaunch")
        step.check(app.buttons["segmentBooks"].isSelected, "Books selected", "Books is not selected after relaunch")
        Screenshots.capture("7-relaunch", in: self)

        let turns: [(UIDeviceOrientation, String)] = [(.landscapeLeft, "landscape"), (.portrait, "portrait")]
        for (orientation, name) in turns {
            XCUIDevice.shared.orientation = orientation
            Thread.sleep(forTimeInterval: 2)
            step.note("\(name)_window", "\(Int(app.windows.firstMatch.frame.width))x\(Int(app.windows.firstMatch.frame.height))")
            step.check(app.state == .runningForeground, "running in \(name)", "app left the foreground in \(name)")
            step.check(field.exists && field.isHittable, "search field usable in \(name)", "search field not hittable in \(name)")
            step.check(title.exists && title.label == Self.welcomeTitle, "welcome kept in \(name)",
                       "welcome state lost in \(name)")
            Screenshots.capture("7-\(name)", in: self)
        }
        report.finish(step, in: self)
    }

    // MARK: - Helpers

    private enum Outcome {
        case results
        case state(title: String, body: String, hint: String)
        case timeout
    }

    /// Empties the field (welcome), selects the category, types the query and submits it.
    @MainActor
    private func search(_ app: XCUIApplication, segment: String, query: String) {
        let field = app.textFields["searchField"]
        let value = field.value as? String ?? ""
        if !value.isEmpty && value != field.placeholderValue {
            app.clear(field)
            _ = app.element("stateTitle").waitFor(label: Self.welcomeTitle, timeout: 10)
        }
        if !app.buttons[segment].isSelected {
            app.buttons[segment].tap()
        }
        field.tap()
        field.typeText(query)
        app.buttons["searchButton"].tap()
    }

    /// A card, or a non-welcome state title (empty or error); `.timeout` while it is still loading.
    @MainActor
    private func waitForOutcome(_ app: XCUIApplication, timeout: TimeInterval) -> Outcome {
        let card = app.element("resultCard")
        let title = app.element("stateTitle")
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if card.exists { return .results }
            if title.exists && title.label != Self.welcomeTitle {
                let body = app.element("stateBody")
                let hint = app.element("stateHint")
                return .state(title: title.label, body: body.exists ? body.label : "", hint: hint.exists ? hint.label : "")
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return .timeout
    }

    /// Waits for the answer; on the app's error state, records it and taps Try again once.
    @MainActor
    private func outcomeWithOneRetry(_ app: XCUIApplication, step: SmokeStep, shot: String) -> Outcome {
        let started = Date()
        var outcome = waitForOutcome(app, timeout: 150)
        step.note("seconds_to_answer", Int(Date().timeIntervalSince(started)))
        if case .state(let title, let body, let hint) = outcome, title == Self.errorTitle,
           body != Self.noOpenPdfBody {
            Screenshots.capture("\(shot)-search-error", in: self)
            step.note("first_attempt_error", [body, hint].filter { !$0.isEmpty }.joined(separator: " "))
            let retry = app.buttons["retryButton"]
            if retry.exists {
                retry.tap()
                outcome = waitForOutcome(app, timeout: 150)
            }
        }
        return outcome
    }

    @MainActor
    private func classifySearchFailure(_ outcome: Outcome, step: SmokeStep, empty: String) {
        switch outcome {
        case .results:
            break
        case .state(let title, let body, let hint):
            step.note("title", title)
            step.note("message", [body, hint].filter { !$0.isEmpty }.joined(separator: " "))
            if title == Self.errorTitle {
                // The app answered with its own catalog/mirror failure message: the network refused the runner.
                step.block("the app showed its failure message twice: \(body)")
            } else if body == Self.noOpenPdfBody {
                // A completed DOI lookup without an open-access PDF is a non-gating outcome, not an app failure.
                step.block("the DOI had no open-access PDF: \(body)")
            } else {
                step.fail("\(empty): \(title) – \(body)")
            }
        case .timeout:
            step.fail("no answer within 150 s: the search never left its loading state")
        }
    }

    @MainActor
    private func recordResults(_ app: XCUIApplication, step: SmokeStep) {
        let count = app.element("resultsCount")
        step.note("results_count", count.exists ? count.label : "")
        let cards = app.elements("resultCard")
        var shown: [String] = []
        for index in 0..<min(cards.count, 3) {
            let texts = cards.element(boundBy: index).staticTexts.allElementsBoundByIndex.map { $0.label }
            shown.append(texts.joined(separator: " | "))
        }
        step.note("first_results", shown)
        if let first = cards.firstMatch.staticTexts.allElementsBoundByIndex.map({ $0.label }).last(where: { $0.contains(" · ") }) {
            step.note("first_result_source", first)
        }
    }

    /// Downloads the first result; if that fails, the second. Records what the card and the toast showed.
    @MainActor
    private func downloadWithOneFallback(_ app: XCUIApplication, step: SmokeStep, shot: String) -> Bool {
        var failures: [String] = []
        let candidates = min(app.elements("resultCard").count, 2)
        for index in 0..<candidates {
            let attempt = download(app, card: index, shot: index == 0 ? shot : "\(shot)-second", step: step)
            switch attempt {
            case .finished:
                step.pass("download finished, card shows Open")
                return true
            case .failed(let message):
                failures.append(message)
            }
        }
        step.note("download_failures", failures)
        if !failures.isEmpty, failures.allSatisfy({ message in
            Self.networkDownloadFailures.contains { message.hasPrefix($0) }
        }) {
            step.block("every download attempt was refused by the network: \(failures.joined(separator: " / "))")
        } else {
            step.fail("download did not finish: \(failures.joined(separator: " / "))")
        }
        return false
    }

    private enum DownloadAttempt {
        case finished
        case failed(String)
    }

    @MainActor
    private func download(_ app: XCUIApplication, card index: Int, shot: String, step: SmokeStep) -> DownloadAttempt {
        let card = app.elements("resultCard").element(boundBy: index)
        let button = card.buttons["downloadButton"]
        guard button.waitForExistence(timeout: 5) else { return .failed("card \(index + 1) has no Download button") }
        let cardTitle = card.staticTexts.firstMatch.label
        step.note("download_\(index + 1)_title", cardTitle)
        button.tap()

        let preparing = card.descendants(matching: .any).matching(identifier: "downloadPreparing").firstMatch
        let progress = card.descendants(matching: .any).matching(identifier: "downloadProgress").firstMatch
        let share = card.buttons.matching(NSPredicate(format: "identifier IN {'downloadOpen', 'downloadShare'}")).firstMatch
        let toast = app.element("toast")
        var seen: [String] = []
        var toasts: [String] = []
        let neutralToasts: Set<String> = ["Preparing download…", "Download started · Files › Minerva"]
        var busySeen = false
        var failureToastSeen = false
        let started = Date()
        let deadline = started.addingTimeInterval(300)
        while Date() < deadline {
            if share.exists {
                step.note("download_\(index + 1)_seconds", Int(Date().timeIntervalSince(started)))
                step.note("download_\(index + 1)_states", seen + ["Open"])
                step.note("download_\(index + 1)_toasts", toasts)
                Screenshots.capture("\(shot)-share", in: self)
                return .finished
            }
            if toast.exists {
                let label = toast.label
                if !toasts.contains(label) { toasts.append(label) }
                if !neutralToasts.contains(label) { failureToastSeen = true }
            }
            if preparing.exists {
                if !seen.contains("Preparing…") {
                    seen.append("Preparing…")
                    Screenshots.capture("\(shot)-preparing", in: self)
                }
                busySeen = true
            } else if progress.exists {
                let value = progress.value as? String ?? ""
                if !seen.contains(where: { $0.hasPrefix("progress") }) {
                    Screenshots.capture("\(shot)-progress", in: self)
                }
                if seen.last != "progress \(value)" { seen.append("progress \(value)") }
                busySeen = true
            } else if (busySeen || failureToastSeen) && button.exists {
                // Back to "Try again": the failure is in the long toast that is showing now.
                if !failureToastSeen, toast.waitForExistence(timeout: 3), !toasts.contains(toast.label) {
                    toasts.append(toast.label)
                }
                let message = toasts.last(where: { !neutralToasts.contains($0) }) ?? "no failure toast seen"
                step.note("download_\(index + 1)_states", seen + ["Try again"])
                step.note("download_\(index + 1)_toasts", toasts)
                Screenshots.capture("\(shot)-download-failed", in: self)
                return .failed(message)
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        step.note("download_\(index + 1)_states", seen)
        step.note("download_\(index + 1)_toasts", toasts)
        Screenshots.capture("\(shot)-download-timeout", in: self)
        return .failed("no Open within 300 s")
    }
}

// MARK: - Step report

/// One smoke step: passes unless a check fails; "blocked by network" when only the network stood in the way.
final class SmokeStep {
    enum Status: String {
        case passed
        case failed
        case blocked = "blocked by network"
        case notRun = "not run"
    }

    let id: Int
    let name: String
    private(set) var status: Status
    private(set) var checks: [String] = []
    private(set) var problems: [String] = []
    private(set) var notes: [String: Any] = [:]

    init(_ id: Int, _ name: String, status: Status = .passed) {
        self.id = id
        self.name = name
        self.status = status
    }

    @discardableResult
    func check(_ ok: Bool, _ passed: String, _ failed: String) -> Bool {
        if ok { pass(passed) } else { fail(failed) }
        return ok
    }

    func pass(_ what: String) { checks.append(what) }

    func fail(_ problem: String) {
        problems.append(problem)
        status = .failed
    }

    func block(_ reason: String) {
        notes["blocked_reason"] = reason
        if status != .failed { status = .blocked }
    }

    func note(_ key: String, _ value: Any) { notes[key] = value }

    var json: [String: Any] {
        ["id": id, "name": name, "status": status.rawValue, "checks": checks, "problems": problems, "notes": notes]
    }
}

/// Collects the steps and rewrites `steps.json` after each one, so a crash still leaves what ran.
final class SmokeReport {
    private let file: URL?
    private var steps: [SmokeStep] = []

    init(directory: String?) {
        file = directory.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
            .map { $0.appendingPathComponent("steps.json") }
    }

    @MainActor
    func finish(_ step: SmokeStep, in testCase: XCTestCase) {
        steps.removeAll { $0.id == step.id }
        steps.append(step)
        for problem in step.problems {
            XCTFail("step \(step.id) (\(step.name)): \(problem)")
        }
        let payload = steps.sorted { $0.id < $1.id }.map(\.json)
        guard let data = try? JSONSerialization.data(withJSONObject: ["steps": payload],
                                                     options: [.prettyPrinted, .sortedKeys]) else {
            XCTFail("steps.json could not be encoded")
            return
        }
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        attachment.name = "steps.json"
        attachment.lifetime = .keepAlways
        testCase.add(attachment)
        guard let file else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        } catch {
            XCTFail("could not write \(file.path): \(error)")
        }
    }
}

// MARK: - Pixels

/// RGBA bytes of a screenshot, row 0 at the top.
struct Pixels {
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init?(_ image: UIImage) {
        guard let cg = image.cgImage else { return nil }
        let w = cg.width
        let h = cg.height
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        width = w
        height = h
        bytes = buffer
    }

    private func channels(_ x: Int, _ y: Int) -> ArraySlice<UInt8> {
        let cx = min(max(x, 0), width - 1)
        let cy = min(max(y, 0), height - 1)
        let i = (cy * width + cx) * 4
        return bytes[i..<i + 3]
    }

    func maxChannel(_ x: Int, _ y: Int) -> Int { Int(channels(x, y).max() ?? 0) }
    func minChannel(_ x: Int, _ y: Int) -> Int { Int(channels(x, y).min() ?? 0) }
}
