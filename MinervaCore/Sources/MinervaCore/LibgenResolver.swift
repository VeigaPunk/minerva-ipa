import Foundation

/// Port of `com.minervaapk.data.LibgenResolver`: turns a LibGen get.php URL into the keyed, redirected CDN URL.
/// A plain get.php request from a download client receives the ads HTML page instead of the file.
public struct LibgenResolver: Sendable {
    private static let pageLimit = 128 * 1024
    private static let attempts = 2
    private static let maxRedirects = 3
    private static let timeout: TimeInterval = 20
    /// Byte-identical to the APK's resolver agent (proven live to receive the keyed ads page).
    static let agent = "AndroidDownloadManager/14 (Linux; U; Android 14; Pixel 7 Build/AP1A)"

    private let transport: HTTPTransport

    public init(transport: HTTPTransport) {
        self.transport = transport
    }

    /// Non-LibGen URLs are returned unchanged with zero requests. Throws CancellationError when the Task is
    /// cancelled, else `DownloadFailure.unavailable` with each mirror's last failure, in rotation order.
    public func resolve(_ raw: String) async throws -> String {
        guard let md5 = CatalogUrls.libgenMd5(raw), let first = try? JavaURI(raw).host else { return raw }
        var failures: [MirrorFailure] = []
        for host in LibgenResolver.hosts(first) {
            var reason = MirrorFailure.Reason.noFile
            for _ in 0..<LibgenResolver.attempts {
                try Task.checkCancellation()
                do {
                    guard let key = try await key(host, md5) else {
                        reason = .noFile
                        continue
                    }
                    if let file = try await file(try JavaURI("https://" + host + "/get.php?md5=" + md5 + "&key=" + key)) {
                        return file
                    }
                    reason = .noFile
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    try Task.checkCancellation()
                    reason = MirrorFailure.Reason(error)
                }
            }
            failures.append(MirrorFailure(host: host, reason: reason))
        }
        throw DownloadFailure.unavailable(failures)
    }

    static func hosts(_ first: String) -> [String] {
        var hosts = [first.lowercased()]
        for mirror in CatalogUrls.libgenMirrors {
            if let host = try? JavaURI(mirror).host, !hosts.contains(host) { hosts.append(host) }
        }
        return hosts
    }

    private func open(_ uri: JavaURI, _ headers: [String: String]) async throws -> HTTPResponse {
        var all = headers
        all["User-Agent"] = LibgenResolver.agent
        return try await transport.open(uri, headers: all, timeout: LibgenResolver.timeout)
    }

    /// Reads the ads page and returns its download key, or nil when the page carries none.
    private func key(_ host: String, _ md5: String) async throws -> String? {
        let response = try await open(try JavaURI("https://" + host + "/ads.php?md5=" + md5), ["Accept": "text/html"])
        defer { response.close() }
        if response.status != 200 { throw StatusError(status: response.status) }
        let page: Data
        do {
            page = try await response.body(limit: LibgenResolver.pageLimit)
        } catch CatalogLimitError.tooLarge {
            // Java scans only the first 128 KiB; the transport contract cannot hand back a prefix, so an
            // oversized ads page counts as a page without a key.
            return nil
        }
        try Task.checkCancellation()
        return LibgenResolver.key(in: page)
    }

    /// `get\.php\?md5=[0-9a-fA-F]{32}&(?:amp;)?key=([A-Za-z0-9]+)` over the ISO-8859-1 page (one char per byte).
    static func key(in page: Data) -> String? {
        let bytes = [UInt8](page)
        let head = Array("get.php?md5=".utf8)
        var start = 0
        while start + head.count + 32 < bytes.count {
            defer { start += 1 }
            guard bytes[start..<(start + head.count)].elementsEqual(head) else { continue }
            var index = start + head.count
            guard bytes[index..<(index + 32)].allSatisfy(isHex) else { continue }
            index += 32
            guard bytes[index] == UInt8(ascii: "&") else { continue }
            index += 1
            let amp = Array("amp;key=".utf8), plain = Array("key=".utf8)
            if bytes[index...].starts(with: amp) {
                index += amp.count
            } else if bytes[index...].starts(with: plain) {
                index += plain.count
            } else {
                continue
            }
            let keyStart = index
            while index < bytes.count && isAlphanumeric(bytes[index]) { index += 1 }
            if index > keyStart { return String(decoding: bytes[keyStart..<index], as: UTF8.self) }
        }
        return nil
    }

    private static func isHex(_ byte: UInt8) -> Bool {
        (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x46) || (byte >= 0x61 && byte <= 0x66)
    }

    private static func isAlphanumeric(_ byte: UInt8) -> Bool {
        (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
    }

    /// Follows the keyed URL to the file host without downloading the file; nil if it is not a file.
    private func file(_ start: JavaURI) async throws -> String? {
        var uri = start
        var redirects = 0
        while true {
            try Task.checkCancellation()
            let response = try await open(uri, ["Range": "bytes=0-0"])
            defer { response.close() }
            let status = response.status
            if [301, 302, 303, 307, 308].contains(status) {
                guard redirects != LibgenResolver.maxRedirects, let location = response.header("Location"), !location.isEmpty else {
                    return nil
                }
                uri = try uri.resolve(location)
                if !LibgenResolver.fileHost(uri) { return nil }
                redirects += 1
                continue
            }
            if (status == 200 || status == 206), let type = response.contentType,
               !JavaString.startsWith(JavaString.trim(type).lowercased(), "text/html") {
                return uri.toASCIIString()
            }
            if status != 200 && status != 206 { throw StatusError(status: status) }
            return nil
        }
    }

    private static func fileHost(_ uri: JavaURI) -> Bool {
        guard let scheme = uri.scheme, let host = uri.host else { return false }
        return JavaString.equalsIgnoreCase("https", scheme) && uri.rawUserInfo == nil
            && (uri.port == -1 || uri.port == 443)
            && (host.lowercased().hasSuffix(".booksdl.lc") || CatalogUrls.isLibgenHost(host))
    }
}
