import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Why one LibGen mirror did not deliver. Kept through the fallback so the final message can say whether the
/// mirrors timed out, refused (an HTTP status, often a network or regional block) or could not be reached.
public struct MirrorFailure: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        case timedOut
        case status(Int)
        case unreachable
        /// The mirror answered, but with a page the parser, the size cap or the redirect rules rejected.
        case unreadable
        /// The download resolver found no key, or the keyed link did not lead to a file.
        case noFile

        init(_ error: Error) {
            switch error {
            case TransportError.timedOut: self = .timedOut
            case TransportError.unreachable: self = .unreachable
            case let failure as StatusError: self = .status(failure.status)
            default: self = .unreadable
            }
        }
    }

    public let host: String
    public let reason: Reason

    public init(host: String, reason: Reason) {
        self.host = host
        self.reason = reason
    }

    public var summary: String {
        switch reason {
        case .timedOut: return host + " timed out"
        case .status(let status): return host + " answered HTTP \(status)"
        case .unreachable: return host + " could not be reached"
        case .unreadable: return host + " sent an unreadable page"
        case .noFile: return host + " offered no file"
        }
    }

    /// "libgen.li timed out; libgen.bz answered HTTP 403", in mirror order; nil when no mirror failed.
    public static func list(_ failures: [MirrorFailure]) -> String? {
        failures.isEmpty ? nil : failures.map(\.summary).joined(separator: "; ")
    }
}

/// A non-2xx answer, kept as a number until the message is chosen.
struct StatusError: Error, Equatable {
    let status: Int
}

/// Why a download did not end with a file in Documents. Each case names what the user can retry.
public enum DownloadFailure: Error, Equatable, Sendable {
    /// Every LibGen mirror failed to hand over the file, in rotation order.
    case unavailable([MirrorFailure])
    case invalidLink
    case status(Int)
    /// A captcha, ads or error page instead of the book or paper.
    case webPage
    case storage
    case timedOut
    case connection
    case other

    public var message: String {
        switch self {
        case .unavailable(let failures):
            let detail = MirrorFailure.list(failures).map { " (" + $0 + ")" } ?? ""
            return "LibGen didn’t hand over the file" + detail
                + ". Try again, try another network, or choose another result."
        case .invalidLink:
            return "This result has no usable download link. Choose another result."
        case .status(let status):
            return "The server answered HTTP \(status) instead of the file. Try again later or choose another result."
        case .webPage:
            return "The server sent a web page instead of the file. Choose another result."
        case .storage:
            return "Couldn’t save the file. Free some storage and try again."
        case .timedOut:
            return "The download timed out. Try again."
        case .connection:
            return "The connection dropped. Check your connection and try again."
        case .other:
            return "Download didn’t finish. Try again or choose another result."
        }
    }

    /// The verdict on a transfer that delivered a body: nil when it is the file.
    public init?(status: Int?, mimeType: String?) {
        guard let status else {
            self = .other
            return
        }
        if !(200..<300).contains(status) {
            self = .status(status)
        } else if mimeType?.lowercased() == "text/html" {
            self = .webPage
        } else {
            return nil
        }
    }

    /// The verdict on a downloaded file's first 1024 bytes, whatever Content-Type claimed: nil when the content
    /// matches its extension, `.webPage` for a page or wrong file served as a book or paper, or `.storage` when
    /// the file cannot be read. PDFs use the same "%PDF-" rule as `CatalogRepository.servesPdf`.
    public init?(contentsOf url: URL, filename: String) {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            self = .storage
            return
        }
        defer { _ = try? handle.close() }
        let prefix: Data
        do {
            prefix = try handle.read(upToCount: 1024) ?? Data()
        } catch {
            self = .storage
            return
        }
        switch URL(fileURLWithPath: filename).pathExtension.lowercased() {
        case "pdf":
            guard prefix.range(of: Data("%PDF-".utf8)) != nil else {
                self = .webPage
                return
            }
        case "epub":
            guard prefix.starts(with: Data([0x50, 0x4B, 0x03, 0x04])) else {
                self = .webPage
                return
            }
        default:
            break
        }
        return nil
    }

    /// A transfer that ended with an error before any body was delivered.
    public init(transferError error: Error) {
        guard let urlError = error as? URLError else {
            self = .other
            return
        }
        switch urlError.code {
        case .timedOut:
            self = .timedOut
        case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
             .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed:
            self = .connection
        case .cannotCreateFile, .cannotOpenFile, .cannotWriteToFile, .cannotMoveFile, .cannotRemoveFile:
            self = .storage
        default:
            self = .other
        }
    }
}
