import Foundation
import MinervaCore
import UIKit

/// iOS stand-in for Android's DownloadManager: a background URLSession that keeps transferring while the app is
/// suspended, files each finished download into Documents (visible in Files › On My iPhone › Minerva) and keeps
/// per-work button state for the result cards.
@MainActor
final class DownloadCenter: ObservableObject {
    static let sessionIdentifier = "com.minervaapk.downloads"
    static let shared = DownloadCenter()

    struct Toast: Equatable {
        let id: Int
        let message: String
    }

    /// Card state, held once. Mutated only through `apply`, which publishes only real changes.
    private var ledger = DownloadLedger()
    @Published private(set) var toast: Toast?
    /// Last failure shown on each failed card until that work is retried, cancelled or finishes.
    private(set) var lastFailureMessage: [String: String] = [:]

    private let resolver: LibgenResolver
    private let sessionDelegate = DownloadSessionDelegate()
    private lazy var session: URLSession = makeSession()
    private var backgroundEventsCompletion: (() -> Void)?
    private var preparationTasks: [String: Task<Void, Never>] = [:]
    private var toastSerial = 0
    private var toastDismissal: Task<Void, Never>?
    #if DEBUG
    private let fixtures: FixtureDownloader?
    #endif

    private init() {
        resolver = LibgenResolver(transport: AppEnvironment.transport)
        #if DEBUG
        fixtures = AppEnvironment.usesFixtures ? FixtureDownloader() : nil
        if fixtures != nil { return }
        #endif
        sessionDelegate.center = self
        reconnect()
    }

    // MARK: - Card state

    func state(for workID: String) -> DownloadState {
        let state = ledger.state(workID)
        // A file the user deleted in Files can be fetched again.
        if case .finished(let url) = state, !FileManager.default.fileExists(atPath: url.path) {
            return .idle
        }
        return state
    }

    func download(_ work: Work) {
        var ticket: DownloadLedger.Ticket?
        apply { ledger in
            ticket = ledger.request(work.id)
            if ticket != nil { lastFailureMessage[work.id] = nil }
            return ticket != nil
        }
        guard let ticket else { return }
        showToast(Strings.downloadPreparing, long: false)
        #if DEBUG
        if let fixtures {
            preparationTasks[work.id] = fixtures.run(work, ticket, center: self)
            return
        }
        #endif
        let task = Task { [resolver] in
            defer { preparationFinished(work.id, ticket: ticket) }
            do {
                // LibGen get.php links resolve to their keyed file URL first (off the main actor); other links
                // come back unchanged.
                let url = try await resolver.resolve(work.downloadUrl)
                try Task.checkCancellation()
                try enqueue(work, url, ticket)
                began(ticket)
            } catch is CancellationError {
                withdrawn(ticket)
            } catch let failure as DownloadFailure {
                failed(ticket, failure)
            } catch {
                failed(ticket, .other)
            }
        }
        preparationTasks[work.id] = task
    }

    /// Stops link resolution and any URLSession transfer for the work. The bumped serial drops their callbacks.
    func cancel(workID: String) {
        let serial = ledger.serial(workID)
        apply { ledger in
            guard ledger.cancel(workID) else { return false }
            lastFailureMessage[workID] = nil
            return true
        }
        preparationTasks.removeValue(forKey: workID)?.cancel()
        #if DEBUG
        if fixtures != nil { return }
        #endif
        session.getAllTasks { tasks in
            for task in tasks {
                guard let tag = DownloadTag(task.taskDescription), tag.workID == workID else { continue }
                if let serial, (tag.serial ?? 0) != serial { continue }
                task.cancel()
            }
        }
    }

    private func enqueue(_ work: Work, _ raw: String, _ ticket: DownloadLedger.Ticket) throws {
        guard let filename = try? DownloadNames.filename(work.title, work.fileExtension),
              CatalogUrls.isDownloadUrl(raw, work.fileExtension), let url = URL(string: raw) else {
            throw DownloadFailure.invalidLink
        }
        var request = URLRequest(url: url)
        if !CatalogUrls.isLibgenDownload(work.downloadUrl) {
            // Sci-Hub answered the catalog's PDF probe for this agent; ask for the file the same way.
            request.setValue(CatalogRepository.browserAgent, forHTTPHeaderField: "User-Agent")
        }
        let task = session.downloadTask(with: request)
        // The mapping travels with the task, so a relaunch after background completion still files it correctly.
        task.taskDescription = DownloadTag(ticket: ticket, filename: filename).encoded
        task.resume()
    }

    // MARK: - Transitions (session delegate and fixture downloader); each one is dropped unless its ticket is current

    func began(_ ticket: DownloadLedger.Ticket) {
        if apply({ $0.began(ticket) }) {
            showToast(Strings.downloadStarted, long: false)
        }
    }

    func progressed(_ ticket: DownloadLedger.Ticket, _ progress: DownloadProgress) {
        apply { $0.progressed(ticket, progress) }
    }

    func finished(_ ticket: DownloadLedger.Ticket, _ file: URL) {
        let accepted = apply { ledger in
            guard ledger.finished(ticket, file) else { return false }
            lastFailureMessage[ticket.workID] = nil
            return true
        }
        if !accepted {
            // Cancelled after the transfer was filed: a dropped ticket never leaves an unowned file behind.
            try? FileManager.default.removeItem(at: file)
        } else if UIAccessibility.isVoiceOverRunning {
            // Open/Open in… replaces the progress button without a toast; VoiceOver needs to hear it is ready.
            let name = file.deletingPathExtension().lastPathComponent
            UIAccessibility.post(notification: .announcement, argument: Strings.downloadFinished(name))
        }
    }

    func failed(_ ticket: DownloadLedger.Ticket, _ failure: DownloadFailure) {
        if apply({ ledger in
            guard ledger.failed(ticket) else { return false }
            lastFailureMessage[ticket.workID] = failure.message
            return true
        }) {
            showToast(failure.message, long: true)
        }
    }

    /// A cancelled preparation is not a failure: the card returns to Download without a toast.
    func withdrawn(_ ticket: DownloadLedger.Ticket) {
        apply { ledger in
            guard ledger.withdrawn(ticket) else { return false }
            lastFailureMessage[ticket.workID] = nil
            return true
        }
    }

    func preparationFinished(_ workID: String, ticket: DownloadLedger.Ticket) {
        guard ledger.serial(workID) == ticket.serial else { return }
        preparationTasks[workID] = nil
    }

    @discardableResult
    private func apply(_ change: (inout DownloadLedger) -> Bool) -> Bool {
        guard change(&ledger) else { return false }
        // Published after the change, still within this main-actor turn, before SwiftUI's next render pass.
        objectWillChange.send()
        return true
    }

    // MARK: - Toast

    func showToast(_ message: String, long: Bool) {
        toastSerial += 1
        let current = Toast(id: toastSerial, message: message)
        toast = current
        toastDismissal?.cancel()
        toastDismissal = Task { [weak self] in
            // Toast.LENGTH_SHORT / LENGTH_LONG.
            try? await Task.sleep(nanoseconds: long ? 3_500_000_000 : 2_000_000_000)
            guard !Task.isCancelled, let self, self.toast == current else { return }
            self.toast = nil
        }
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    // MARK: - Background session

    func storeBackgroundEventsCompletion(_ completion: @escaping () -> Void) {
        backgroundEventsCompletion = completion
        #if DEBUG
        if fixtures != nil {
            finishBackgroundEvents()
            return
        }
        #endif
        _ = session
    }

    func finishBackgroundEvents() {
        let completion = backgroundEventsCompletion
        backgroundEventsCompletion = nil
        completion?()
    }

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        // The default is seven days; bound a stalled or trickling transfer so it cannot stay stuck forever.
        configuration.timeoutIntervalForResource = 2 * 60 * 60
        // Like the rest of the app, downloads leave no cookies or cache behind.
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        let queue = OperationQueue()
        queue.name = "Minerva downloads"
        queue.maxConcurrentOperationCount = 1
        return URLSession(configuration: configuration, delegate: sessionDelegate, delegateQueue: queue)
    }

    /// Recreating the session reattaches tasks that kept running while the app was gone.
    private func reconnect() {
        session.getAllTasks { [self] tasks in
            let running: [(DownloadLedger.Ticket, DownloadProgress)] = tasks.compactMap { task in
                guard task.state == .running || task.state == .suspended,
                      let tag = DownloadTag(task.taskDescription) else { return nil }
                return (tag.ticket, DownloadProgress(written: task.countOfBytesReceived,
                                                     expected: task.countOfBytesExpectedToReceive))
            }
            guard !running.isEmpty else { return }
            Task { @MainActor in
                for (ticket, progress) in running {
                    self.progressed(ticket, progress)
                }
            }
        }
    }
}

/// Request ticket and final filename, stored in `URLSessionTask.taskDescription` as JSON.
struct DownloadTag: Codable, Sendable {
    let workID: String
    /// Absent in tags written by 0.1.0; such a transfer is adopted only while its work has no newer request.
    let serial: UInt64?
    let filename: String

    init(ticket: DownloadLedger.Ticket, filename: String) {
        workID = ticket.workID
        serial = ticket.serial
        self.filename = filename
    }

    init?(_ description: String?) {
        guard let data = description?.data(using: .utf8),
              let tag = try? JSONDecoder().decode(DownloadTag.self, from: data) else { return nil }
        self = tag
    }

    var ticket: DownloadLedger.Ticket {
        DownloadLedger.Ticket(workID: workID, serial: serial ?? 0)
    }

    var encoded: String {
        guard let data = try? JSONEncoder().encode(self) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// Places finished files in Documents with Android-style collision names: "Name.pdf", "Name (1).pdf", …
enum DownloadFiles {
    static func documents() throws -> URL {
        try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    }

    /// Opens the Files app at the app's folder.
    @MainActor
    static func showInFiles() {
        guard let folder = try? documents(),
              var link = URLComponents(url: folder, resolvingAgainstBaseURL: false) else { return }
        link.scheme = "shareddocuments"
        if let url = link.url { UIApplication.shared.open(url) }
    }

    static func destination(for filename: String) throws -> URL {
        let directory = try documents()
        let name = filename as NSString
        let base = name.deletingPathExtension
        let ext = name.pathExtension
        var candidate = directory.appendingPathComponent(filename, isDirectory: false)
        var suffix = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            let numbered = ext.isEmpty ? "\(base) (\(suffix))" : "\(base) (\(suffix)).\(ext)"
            candidate = directory.appendingPathComponent(numbered, isDirectory: false)
            suffix += 1
        }
        return candidate
    }

    static func move(_ location: URL, as filename: String) throws -> URL {
        let target = try destination(for: filename)
        try FileManager.default.moveItem(at: location, to: target)
        return target
    }

    static func write(_ data: Data, as filename: String) throws -> URL {
        let target = try destination(for: filename)
        try data.write(to: target, options: .withoutOverwriting)
        return target
    }
}

/// URLSession delegate on a private serial queue. The temporary file must be moved before
/// `didFinishDownloadingTo` returns, so filing happens here; card state hops to the main actor.
final class DownloadSessionDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    /// Set once on the main actor before the session exists.
    weak var center: DownloadCenter?
    // Touched only on the session's serial delegate queue.
    private var lastBucket: [Int: Int64] = [:]
    private var settled = Set<Int>()

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        // One update per whole percent (or per 256 KiB when the length is unknown); the tag is decoded only then.
        let bucket = totalBytesExpectedToWrite > 0
            ? totalBytesWritten * 100 / totalBytesExpectedToWrite
            : -(totalBytesWritten / 262_144) - 1
        guard lastBucket[downloadTask.taskIdentifier] != bucket,
              let tag = DownloadTag(downloadTask.taskDescription) else { return }
        lastBucket[downloadTask.taskIdentifier] = bucket
        let progress = DownloadProgress(written: totalBytesWritten, expected: totalBytesExpectedToWrite)
        let center = self.center
        Task { @MainActor in
            center?.progressed(tag.ticket, progress)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let tag = DownloadTag(downloadTask.taskDescription) else { return }
        settled.insert(downloadTask.taskIdentifier)
        lastBucket[downloadTask.taskIdentifier] = nil
        let http = downloadTask.response as? HTTPURLResponse
        // A non-2xx answer, a web page or bytes that are not PDF/EPUB (captcha, ads, error page) is not the book or paper.
        let outcome: Result<URL, DownloadFailure>
        if let failure = DownloadFailure(status: http?.statusCode, mimeType: http?.mimeType) {
            outcome = .failure(failure)
        } else if let failure = DownloadFailure(contentsOf: location, filename: tag.filename) {
            outcome = .failure(failure)
        } else if let file = try? DownloadFiles.move(location, as: tag.filename) {
            outcome = .success(file)
        } else {
            outcome = .failure(.storage)
        }
        let center = self.center
        Task { @MainActor in
            switch outcome {
            case .success(let file): center?.finished(tag.ticket, file)
            case .failure(let failure): center?.failed(tag.ticket, failure)
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let alreadySettled = settled.remove(task.taskIdentifier) != nil
        lastBucket[task.taskIdentifier] = nil
        guard let error, !alreadySettled, let tag = DownloadTag(task.taskDescription) else { return }
        let failure = DownloadFailure(transferError: error)
        let center = self.center
        Task { @MainActor in
            center?.failed(tag.ticket, failure)
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let center = self.center
        Task { @MainActor in
            center?.finishBackgroundEvents()
        }
    }
}
