import Foundation
import XCTest
@testable import MinervaCore

/// Card state transitions: a stale resolver or transfer never lands on a newer request.
final class DownloadLedgerTests: XCTestCase {
    private let file = URL(fileURLWithPath: "/Documents/Dune.epub")
    private let half = DownloadProgress(written: 50, expected: 100)

    func testRequestIsRefusedWhilePreparingOrDownloading() throws {
        var ledger = DownloadLedger(firstSerial: 1)
        let first = try XCTUnwrap(ledger.request("w"))
        XCTAssertEqual(.preparing, ledger.state("w"))
        XCTAssertNil(ledger.request("w"))
        XCTAssertTrue(ledger.began(first))
        XCTAssertNil(ledger.request("w"))
        XCTAssertTrue(ledger.progressed(first, half))
        XCTAssertEqual(.downloading(half), ledger.state("w"))
        XCTAssertFalse(ledger.progressed(first, half), "an unchanged progress does not republish")
        XCTAssertTrue(ledger.finished(first, file))
        XCTAssertEqual(.finished(file), ledger.state("w"))
    }

    func testStaleEventsFromAFailedRequestNeverOverwriteTheRetry() throws {
        var ledger = DownloadLedger(firstSerial: 1)
        let first = try XCTUnwrap(ledger.request("w"))
        XCTAssertTrue(ledger.began(first))
        XCTAssertTrue(ledger.failed(first))
        let retry = try XCTUnwrap(ledger.request("w"))
        XCTAssertNotEqual(first, retry)
        // Late hops from the first transfer: progress, a second failure, a finish.
        XCTAssertFalse(ledger.progressed(first, half))
        XCTAssertFalse(ledger.failed(first), "a stale failure shows no toast")
        XCTAssertFalse(ledger.finished(first, file))
        XCTAssertFalse(ledger.began(first))
        XCTAssertEqual(.preparing, ledger.state("w"))
        XCTAssertTrue(ledger.began(retry))
        XCTAssertEqual(.downloading(DownloadProgress(written: 0, expected: -1)), ledger.state("w"))
    }

    func testStaleResolverAfterAFinishedDownloadIsIgnored() throws {
        var ledger = DownloadLedger(firstSerial: 1)
        let first = try XCTUnwrap(ledger.request("w"))
        XCTAssertTrue(ledger.began(first))
        XCTAssertTrue(ledger.finished(first, file))
        let again = try XCTUnwrap(ledger.request("w"))
        XCTAssertTrue(ledger.began(again))
        XCTAssertTrue(ledger.progressed(again, half))
        XCTAssertFalse(ledger.began(first))
        XCTAssertFalse(ledger.withdrawn(first))
        XCTAssertFalse(ledger.failed(first))
        XCTAssertEqual(.downloading(half), ledger.state("w"))
    }

    func testLateEventsNeverOverrideTheOutcome() throws {
        var ledger = DownloadLedger(firstSerial: 1)
        let ticket = try XCTUnwrap(ledger.request("w"))
        XCTAssertTrue(ledger.finished(ticket, file))
        XCTAssertFalse(ledger.progressed(ticket, half))
        XCTAssertFalse(ledger.failed(ticket))
        XCTAssertEqual(.finished(file), ledger.state("w"))
    }

    func testCancelledPreparationReturnsToIdleWithoutAFailure() throws {
        var ledger = DownloadLedger(firstSerial: 1)
        let ticket = try XCTUnwrap(ledger.request("w"))
        XCTAssertTrue(ledger.withdrawn(ticket))
        XCTAssertEqual(.idle, ledger.state("w"))
        XCTAssertFalse(ledger.failed(ticket))
        XCTAssertFalse(ledger.began(ticket))
        XCTAssertEqual(.idle, ledger.state("w"))
        XCTAssertNotNil(ledger.request("w"), "the work can be requested again")
    }

    func testCancellationAfterTheTransferBeganIsNotAWithdrawal() throws {
        var ledger = DownloadLedger(firstSerial: 1)
        let ticket = try XCTUnwrap(ledger.request("w"))
        XCTAssertTrue(ledger.began(ticket))
        XCTAssertFalse(ledger.withdrawn(ticket))
        XCTAssertEqual(.downloading(DownloadProgress(written: 0, expected: -1)), ledger.state("w"))
    }

    func testTransfersFromAnEarlierLaunchAreAdoptedOnlyForUnknownWorks() throws {
        var ledger = DownloadLedger(firstSerial: 100)
        let adopted = DownloadLedger.Ticket(workID: "old", serial: 7)
        XCTAssertTrue(ledger.progressed(adopted, half))
        XCTAssertEqual(.downloading(half), ledger.state("old"))
        XCTAssertTrue(ledger.finished(adopted, file))
        XCTAssertEqual(.finished(file), ledger.state("old"))

        _ = try XCTUnwrap(ledger.request("busy"))
        XCTAssertFalse(ledger.progressed(DownloadLedger.Ticket(workID: "busy", serial: 7), half))
        XCTAssertEqual(.preparing, ledger.state("busy"))
    }

    func testProgressFraction() {
        XCTAssertEqual(0.5, half.fraction)
        XCTAssertEqual(1, DownloadProgress(written: 120, expected: 100).fraction)
        XCTAssertEqual(0, DownloadProgress(written: 0, expected: -1).fraction)
        XCTAssertNil(DownloadProgress(written: 10, expected: -1).fraction)
    }
}
