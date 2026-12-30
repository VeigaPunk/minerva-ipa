import Foundation

public struct DownloadProgress: Equatable, Sendable {
    public var written: Int64
    /// -1 when the server sent no length.
    public var expected: Int64

    public init(written: Int64, expected: Int64) {
        self.written = written
        self.expected = expected
    }

    /// Whole-file fraction; nil while bytes arrive for a file of unknown length.
    public var fraction: Double? {
        if expected > 0 { return min(1, Double(written) / Double(expected)) }
        return written == 0 ? 0 : nil
    }
}

public enum DownloadState: Equatable, Sendable {
    case idle
    case preparing
    case downloading(DownloadProgress)
    case finished(URL)
    case failed
}

/// Per-work download state. Every request gets a ticket; resolver, transfer and filing events carry it, and an
/// event whose ticket is not the work's current one never lands, so a late event from an earlier request cannot
/// overwrite a newer one. A ticket the ledger has never seen (a transfer adopted after a relaunch) is taken on
/// only while its work has no entry.
public struct DownloadLedger: Sendable {
    public struct Ticket: Hashable, Sendable {
        public let workID: String
        public let serial: UInt64

        public init(workID: String, serial: UInt64) {
            self.workID = workID
            self.serial = serial
        }
    }

    private struct Entry: Sendable {
        var state: DownloadState
        var serial: UInt64
    }

    private var entries: [String: Entry] = [:]
    private var nextSerial: UInt64

    /// Serials start at a random point so tickets of transfers left by an earlier launch do not collide.
    public init(firstSerial: UInt64 = UInt64.random(in: 1...(UInt64.max >> 1))) {
        nextSerial = firstSerial
    }

    public func state(_ workID: String) -> DownloadState {
        entries[workID]?.state ?? .idle
    }

    /// The serial of the work's entry, whether active or settled.
    public func serial(_ workID: String) -> UInt64? {
        entries[workID]?.serial
    }

    /// A new ticket in `.preparing`, or nil while the work is already preparing or downloading.
    public mutating func request(_ workID: String) -> Ticket? {
        switch entries[workID]?.state {
        case .preparing?, .downloading?:
            return nil
        default:
            let ticket = Ticket(workID: workID, serial: nextSerial)
            nextSerial &+= 1
            entries[workID] = Entry(state: .preparing, serial: ticket.serial)
            return ticket
        }
    }

    /// Preparing → downloading (zero bytes). Only for the current ticket.
    public mutating func began(_ ticket: Ticket) -> Bool {
        guard let entry = entries[ticket.workID], entry.serial == ticket.serial, entry.state == .preparing else {
            return false
        }
        entries[ticket.workID]?.state = .downloading(DownloadProgress(written: 0, expected: -1))
        return true
    }

    /// Byte progress while preparing or downloading; a late event never overrides a finished or failed download.
    public mutating func progressed(_ ticket: Ticket, _ progress: DownloadProgress) -> Bool {
        guard active(ticket) else { return false }
        let next = DownloadState.downloading(progress)
        if entries[ticket.workID]?.state == next { return false }
        entries[ticket.workID] = Entry(state: next, serial: ticket.serial)
        return true
    }

    public mutating func finished(_ ticket: Ticket, _ file: URL) -> Bool {
        guard active(ticket) else { return false }
        entries[ticket.workID] = Entry(state: .finished(file), serial: ticket.serial)
        return true
    }

    /// True when the failure belongs to the current request and should be shown.
    public mutating func failed(_ ticket: Ticket) -> Bool {
        guard active(ticket) else { return false }
        entries[ticket.workID] = Entry(state: .failed, serial: ticket.serial)
        return true
    }

    /// Cancels an active preparation or download. The entry stays in place at `.idle` with a new serial, so late
    /// callbacks from the cancelled ticket are dropped and the work is never adopted as an unknown transfer.
    public mutating func cancel(_ workID: String) -> Bool {
        switch entries[workID]?.state {
        case .preparing?, .downloading?:
            entries[workID] = Entry(state: .idle, serial: nextSerial)
            nextSerial &+= 1
            return true
        default:
            return false
        }
    }

    /// A cancelled preparation goes back to idle silently: cancelling is not a failure.
    public mutating func withdrawn(_ ticket: Ticket) -> Bool {
        guard let entry = entries[ticket.workID], entry.serial == ticket.serial, entry.state == .preparing else {
            return false
        }
        entries[ticket.workID]?.state = .idle
        return true
    }

    /// The ticket is current and its work is preparing or downloading, or the work has no entry (adoption).
    private func active(_ ticket: Ticket) -> Bool {
        guard let entry = entries[ticket.workID] else { return true }
        guard entry.serial == ticket.serial else { return false }
        switch entry.state {
        case .preparing, .downloading: return true
        case .idle, .finished, .failed: return false
        }
    }
}
