import XCTest
@testable import MinervaCore

/// Port of the Android `DownloadNamesTest`.
final class DownloadNamesTests: XCTestCase {
    func testTitleIsANameNotAPath() throws {
        let filename = try DownloadNames.filename(" ../\\..／ 100%2f  Résumé\u{202e} 物語\n\t✨  ", "epub")
        XCTAssertEqual("100 2f Résumé 物語 ✨.epub", filename)
        XCTAssertFalse(filename.contains(".."))
        XCTAssertFalse(filename.contains("/"))
        XCTAssertFalse(filename.contains("\\"))
        XCTAssertThrowsError(try DownloadNames.filename("../..", "pdf"))
        XCTAssertThrowsError(try DownloadNames.filename("OK", "../bad"))
    }

    func testUnicodeNamesStayWithinFilesystemByteLimit() throws {
        let filename = try DownloadNames.filename(String(repeating: "𠜎", count: 100), "pdf")
        XCTAssertTrue(filename.hasSuffix(".pdf"))
        XCTAssertLessThanOrEqual(filename.utf8.count, 200)
        XCTAssertEqual(String(repeating: "𠜎", count: 49) + ".pdf", filename)
    }

    func testDecomposedTitlesAreComposedBeforeCounting() throws {
        // NFKC turns "e" + U+0301 into U+00E9 and the U+FB01 ligature into "fi" (String == would hide the difference).
        let filename = try DownloadNames.filename("Cafe\u{301} \u{FB01}le", "pdf")
        XCTAssertEqual(Array("Caf\u{E9} file.pdf".unicodeScalars), Array(filename.unicodeScalars))
    }
}
