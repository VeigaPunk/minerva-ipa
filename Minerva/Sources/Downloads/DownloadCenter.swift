import Foundation
import MinervaCore
import UIKit

struct DownloadProgress: Equatable, Sendable {
    var written: Int64
    /// -1 when the server sent no length.
    var expected: Int64

    /// Whole-file fraction; nil while bytes arrive for a file of unknown length.
    var fraction: Double? {
        if expected > 0 { return min(1, Double(written) / Double(expected)) }
        return written == 0 ? 0 : nil
    }
}

enum DownloadState: Equatable {
    case idle
    case preparing
    case downloading(DownloadProgress)
    case finished(URL)
    case failed
}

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

    @Published private(set) var states: [String: DownloadState] = [:]
    @Published private(set) var toast: Toast?

    private let resolver: LibgenResolver
    private let sessionDelegate = DownloadSessionDelegate()
    private lazy var session: URLSession = makeSession()
    private var backgroundEventsCompletion: (() -> Void)?
    private var toastSerial = 0
    private var toastDismissal: Task<Void, Never>?
    #if DEBUG
    private let fixtures: FixtureDownloader?
    #endif

    private init() {
        resolver = LibgenResolver(transport: AppEnvironment.makeTransport())
        #if DEBUG
        fixtures = AppEnvironment.usesFixtures ? FixtureDownloader() : nil
        if fixtures != nil { return }
        #endif
        sessionDelegate.center = self
        reconnect()
    }

    // MARK: - Card state

    func state(for workID: String) -> DownloadState {
        let state = states[workID] ?? .idle
        // A file the user deleted in Files can be fetched again.
        if case .finished(let url) = state, !FileManager.default.fileExists(atPath: url.path) {
            return .idle
        }
        return state
    }

    func download(_ work: Work) {
        switch states[work.id] {
        case .preparing?, .downloading?:
            return
        default:
            break
        }
        states[work.id] = .preparing
        showToast(Strings.downloadPreparing, long: false)
        #if DEBUG
        if let fixtures {
            fixtures.run(work, center: self)
            return
        }
        #endif
        Task {
            do {
                // LibGen get.php links resolve to their keyed file URL first; other links come back unchanged.
                let url = try await resolver.resolve(work.downloadUrl)
                try enqueue(work, url)
                began(work.id)
            } catch {
                failed(work.id, message: Strings.downloadUnsupported)
            }
        }
    }

    private func enqueue(_ work: Work, _ raw: String) throws {
        let filename = try DownloadNames.filename(work.title, work.fileExtension)
        guard CatalogUrls.isDownloadUrl(raw, work.fileExtension), let url = URL(string: raw) else {
            throw DownloadError.invalidURL
        }
        var request = URLRequest(url: url)
        if !CatalogUrls.isLibgenDownload(work.downloadUrl) {
            // Sci-Hub answered the catalog's PDF probe for this agent; ask for the file the same way.
            request.setValue(CatalogRepository.browserAgent, forHTTPHeaderField: "User-Agent")
        }
        let task = session.downloadTask(with: request)
        // The mapping travels with the task, so a relaunch after background completion still files it correctly.
        task.taskDescription = DownloadTag(workID: work.id, filename: filename).encoded
        task.resume()
    }

    // MARK: - Transitions (session delegate and fixture downloader)

    func began(_ workID: String) {
        states[workID] = .downloading(DownloadProgress(written: 0, expected: -1))
        showToast(Strings.downloadStarted, long: false)
    }

    func progressed(_ workID: String, _ progress: DownloadProgress) {
        switch states[workID] {
        case .preparing?, .downloading?, nil:
            states[workID] = .downloading(progress)
        default:
            break // a late progress event never overrides a finished or failed download
        }
    }

    func finished(_ workID: String, _ file: URL) {
        states[workID] = .finished(file)
    }

    func failed(_ workID: String, message: String) {
        states[workID] = .failed
        showToast(message, long: true)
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
            let running: [(String, DownloadProgress)] = tasks.compactMap { task in
                guard task.state == .running || task.state == .suspended,
                      let tag = DownloadTag(task.taskDescription) else { return nil }
                return (tag.workID, DownloadProgress(written: task.countOfBytesReceived,
                                                     expected: task.countOfBytesExpectedToReceive))
            }
            Task { @MainActor in
                for (workID, progress) in running {
                    self.progressed(workID, progress)
                }
            }
        }
    }
}

enum DownloadError: Error {
    case invalidURL
}

/// Work id and final filename, stored in `URLSessionTask.taskDescription` as JSON.
struct DownloadTag: Codable, Sendable {
    let workID: String
    let filename: String

    init(workID: String, filename: String) {
        self.workID = workID
        self.filename = filename
    }

    init?(_ description: String?) {
        guard let data = description?.data(using: .utf8),
              let tag = try? JSONDecoder().decode(DownloadTag.self, from: data) else { return nil }
        self = tag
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
        guard let tag = DownloadTag(downloadTask.taskDescription) else { return }
        // One update per whole percent (or per 256 KiB when the length is unknown).
        let bucket = totalBytesExpectedToWrite > 0
            ? totalBytesWritten * 100 / totalBytesExpectedToWrite
            : -(totalBytesWritten / 262_144) - 1
        guard lastBucket[downloadTask.taskIdentifier] != bucket else { return }
        lastBucket[downloadTask.taskIdentifier] = bucket
        let progress = DownloadProgress(written: totalBytesWritten, expected: totalBytesExpectedToWrite)
        let center = self.center
        Task { @MainActor in
            center?.progressed(tag.workID, progress)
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
        var file: URL?
        if let http = downloadTask.response as? HTTPURLResponse,
           (200..<300).contains(http.statusCode),
           // A catalog that answers with a web page (captcha, ads) did not send the book or paper.
           http.mimeType?.lowercased() != "text/html" {
            file = try? DownloadFiles.move(location, as: tag.filename)
        }
        let center = self.center
        Task { @MainActor [file] in
            if let file {
                center?.finished(tag.workID, file)
            } else {
                center?.failed(tag.workID, message: Strings.downloadFailed)
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let alreadySettled = settled.remove(task.taskIdentifier) != nil
        lastBucket[task.taskIdentifier] = nil
        guard error != nil, !alreadySettled, let tag = DownloadTag(task.taskDescription) else { return }
        let center = self.center
        Task { @MainActor in
            center?.failed(tag.workID, message: Strings.downloadFailed)
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let center = self.center
        Task { @MainActor in
            center?.finishBackgroundEvents()
        }
    }
}
