import Foundation

/// `java.net.URISyntaxException` / the `IllegalArgumentException` thrown by `URI.create`.
struct URISyntaxError: Error {
    let reason: String
    init(_ reason: String) { self.reason = reason }
}

/// The subset of `java.net.URI` the catalog relies on: the RFC 2396 parser (server-based authority with a
/// registry fallback), component accessors, `resolve`, `toString` and `toASCIIString`. Hand-written instead of
/// URLComponents so that every Apple OS version and Linux classify URLs exactly like the Android build.
struct JavaURI: Sendable, CustomStringConvertible {
    private(set) var scheme: String?
    /// Only set for opaque URIs (`mailto:x`).
    private var opaquePart: String?
    private(set) var authority: String?
    private(set) var userInfo: String?
    private(set) var host: String?
    private(set) var port = -1
    /// nil only for opaque URIs.
    private(set) var path: String?
    private(set) var query: String?
    private(set) var fragment: String?
    /// `toString()`.
    private(set) var string = ""

    /// `new URI(string)` / `URI.create(string)`.
    init(_ input: String) throws {
        var parser = Parser(input)
        try parser.parse()
        scheme = parser.scheme
        opaquePart = parser.opaquePart
        authority = parser.authority
        userInfo = parser.userInfo
        host = parser.host
        port = parser.port
        path = parser.path
        query = parser.query
        fragment = parser.fragment
        string = input
    }

    private init() {}

    var description: String { string }
    var isOpaque: Bool { path == nil }
    var rawPath: String? { path }
    var rawQuery: String? { query }
    var rawUserInfo: String? { userInfo }

    /// `getRawSchemeSpecificPart()`.
    var rawSchemeSpecificPart: String {
        if let opaquePart { return opaquePart }
        var scalars = Array(string.unicodeScalars)
        if let fragment { scalars.removeLast(fragment.unicodeScalars.count + 1) }
        if let scheme { scalars.removeFirst(scheme.unicodeScalars.count + 1) }
        return String(String.UnicodeScalarView(scalars))
    }

    /// `toASCIIString()`: NFC, then every non-ASCII UTF-8 byte as an uppercase escape.
    func toASCIIString() -> String {
        guard string.unicodeScalars.contains(where: { !$0.isASCII }) else { return string }
        var out = ""
        for byte in string.precomposedStringWithCanonicalMapping.utf8 {
            if byte >= 0x80 {
                out.append("%")
                out.unicodeScalars.append(JavaString.hexDigit(byte >> 4))
                out.unicodeScalars.append(JavaString.hexDigit(byte & 0x0F))
            } else {
                out.unicodeScalars.append(Unicode.Scalar(byte))
            }
        }
        return out
    }

    /// `resolve(String)`: `URI.create(child)` then RFC 2396 section 5.2 as java.net.URI implements it.
    func resolve(_ child: String) throws -> JavaURI {
        let child = try JavaURI(child)
        if child.isOpaque || isOpaque { return child }
        if child.scheme == nil && child.authority == nil && child.path == "" && child.fragment != nil && child.query == nil {
            if let fragment, child.fragment == fragment { return self }
            var resolved = JavaURI()
            resolved.scheme = scheme
            resolved.authority = authority
            resolved.userInfo = userInfo
            resolved.host = host
            resolved.port = port
            resolved.path = path
            resolved.fragment = child.fragment
            resolved.query = query
            resolved.string = resolved.defineString()
            return resolved
        }
        if child.scheme != nil { return child }
        var resolved = JavaURI()
        resolved.scheme = scheme
        resolved.query = child.query
        resolved.fragment = child.fragment
        if child.authority == nil {
            resolved.authority = authority
            resolved.host = host
            resolved.userInfo = userInfo
            resolved.port = port
            let childPath = child.path ?? ""
            if childPath.unicodeScalars.first == "/" {
                resolved.path = child.path
            } else {
                resolved.path = JavaURI.resolvePath(path ?? "", childPath, absolute: scheme != nil)
            }
        } else {
            resolved.authority = child.authority
            resolved.host = child.host
            resolved.userInfo = child.userInfo
            resolved.port = child.port
            resolved.path = child.path
        }
        resolved.string = resolved.defineString()
        return resolved
    }

    private func defineString() -> String {
        var out = ""
        if let scheme { out += scheme + ":" }
        if let opaquePart {
            out += opaquePart
        } else {
            if let host {
                out += "//"
                if let userInfo { out += userInfo + "@" }
                let brackets = host.contains(":") && !host.hasPrefix("[") && !host.hasSuffix("]")
                out += brackets ? "[" + host + "]" : host
                if port != -1 { out += ":" + String(port) }
            } else if let authority {
                out += "//" + authority
            }
            if let path { out += path }
            if let query { out += "?" + query }
        }
        if let fragment { out += "#" + fragment }
        return out
    }

    /// RFC 2396 5.2 (6) as current OpenJDK implements it: a slash-less base of an absolute URI resolves as "/" + child.
    private static func resolvePath(_ base: String, _ child: String, absolute: Bool) -> String {
        let baseScalars = Array(base.unicodeScalars)
        let slash = baseScalars.lastIndex(of: "/")
        var merged = String.UnicodeScalarView()
        if let slash { merged.append(contentsOf: baseScalars[...slash]) }
        if !child.isEmpty {
            if slash == nil && absolute { merged.append("/") }
            merged.append(contentsOf: child.unicodeScalars)
        }
        return normalize(String(merged))
    }

    /// `URI.normalize(String)`: collapses redundant slashes, drops "." and "segment/.." pairs.
    private static func normalize(_ path: String) -> String {
        let scalars = Array(path.unicodeScalars)
        var segments: [(text: String, slash: Bool)] = []
        var index = 0
        while index < scalars.count && scalars[index] == "/" { index += 1 }
        let absolute = index > 0
        var redundant = index > 1
        while index < scalars.count {
            var end = index
            while end < scalars.count && scalars[end] != "/" { end += 1 }
            let text = String(String.UnicodeScalarView(scalars[index..<end]))
            var next = end
            if next < scalars.count {
                next += 1
                while next < scalars.count && scalars[next] == "/" { next += 1; redundant = true }
            }
            segments.append((text, end < scalars.count))
            index = next
        }
        if !redundant && !segments.contains(where: { $0.text == "." || $0.text == ".." }) { return path }
        var kept: [(text: String, slash: Bool)] = []
        for segment in segments {
            if segment.text == "." { continue }
            if segment.text == "..", let last = kept.last, last.text != ".." {
                kept.removeLast()
                continue
            }
            kept.append(segment)
        }
        if !absolute, let first = kept.first, first.text.contains(":") {
            kept.insert((".", true), at: 0)
        }
        var out = absolute ? "/" : ""
        for segment in kept {
            out += segment.text
            if segment.slash { out += "/" }
        }
        return out
    }
}

/// Character classes of java.net.URI (RFC 2396 with the RFC 2732 brackets).
private struct Mask {
    var low: UInt64 = 0
    var high: UInt64 = 0
    var escaped = false

    init(_ chars: String = "", escaped: Bool = false) {
        for scalar in chars.unicodeScalars { add(scalar.value) }
        self.escaped = escaped
    }

    init(range first: Unicode.Scalar, _ last: Unicode.Scalar) {
        for value in first.value...last.value { add(value) }
    }

    private mutating func add(_ value: UInt32) {
        if value < 64 { low |= 1 << UInt64(value) } else { high |= 1 << UInt64(value - 64) }
    }

    func matches(_ value: UInt32) -> Bool {
        if value == 0 { return false }
        if value < 64 { return low & (1 << UInt64(value)) != 0 }
        if value < 128 { return high & (1 << UInt64(value - 64)) != 0 }
        return false
    }

    static func | (lhs: Mask, rhs: Mask) -> Mask {
        var mask = Mask()
        mask.low = lhs.low | rhs.low
        mask.high = lhs.high | rhs.high
        mask.escaped = lhs.escaped || rhs.escaped
        return mask
    }

    static let digit = Mask(range: "0", "9")
    static let alpha = Mask(range: "A", "Z") | Mask(range: "a", "z")
    static let alphanum = digit | alpha
    static let hex = digit | Mask(range: "A", "F") | Mask(range: "a", "f")
    static let dash = Mask("-")
    static let dot = Mask(".")
    static let unreserved = alphanum | Mask("-_.!~*'()")
    static let reserved = Mask(";/?:@&=+$,[]")
    static let escape = Mask(escaped: true)
    static let uric = reserved | unreserved | escape
    static let pchar = unreserved | escape | Mask(":@&=+$,")
    static let path = pchar | Mask(";/")
    static let userInfo = unreserved | escape | Mask(";:&=+$,")
    static let regName = unreserved | escape | Mask("$,;:@&=+")
    static let server = userInfo | alphanum | dash | Mask(".:@[]")
    static let serverPercent = server | Mask("%")
    static let scheme = alpha | digit | Mask("+-.")
    static let scopeId = alphanum | Mask("_.")
    static let ipv6 = hex | Mask(":.")
}

/// Port of `java.net.URI.Parser` with `requireServerAuthority == false`.
private struct Parser {
    let input: [Unicode.Scalar]
    var scheme: String?
    var opaquePart: String?
    var authority: String?
    var userInfo: String?
    var host: String?
    var port = -1
    var path: String?
    var query: String?
    var fragment: String?

    init(_ string: String) { input = Array(string.unicodeScalars) }

    private func substring(_ start: Int, _ end: Int) -> String {
        String(String.UnicodeScalarView(input[start..<end]))
    }

    private func at(_ index: Int, _ end: Int, _ char: Unicode.Scalar) -> Bool {
        index < end && input[index] == char
    }

    /// `scan(start, end, err, stop)`: -1 at a char of `err`, the index of the first char of `stop`, else `end`.
    private func scan(_ start: Int, _ end: Int, err: String = "", stop: String) -> Int {
        var index = start
        while index < end {
            let char = input[index]
            if err.unicodeScalars.contains(char) { return -1 }
            if stop.unicodeScalars.contains(char) { break }
            index += 1
        }
        return index
    }

    /// `scan(start, end, lowMask, highMask)` including escapes and visible non-ASCII "other" chars.
    private func scan(_ start: Int, _ end: Int, _ mask: Mask) throws -> Int {
        var index = start
        while index < end {
            let value = input[index].value
            if mask.matches(value) { index += 1; continue }
            if mask.escaped {
                if value == 0x25 {
                    if index + 3 <= end && Mask.hex.matches(input[index + 1].value) && Mask.hex.matches(input[index + 2].value) {
                        index += 3
                        continue
                    }
                    throw URISyntaxError("Malformed escape pair")
                }
                if value > 128 && !JavaChar.isSpaceChar(input[index]) && !JavaChar.isISOControl(value) {
                    index += 1
                    continue
                }
            }
            break
        }
        return index
    }

    private func checkChars(_ start: Int, _ end: Int, _ mask: Mask) throws {
        if try scan(start, end, mask) < end { throw URISyntaxError("Illegal character") }
    }

    mutating func parse() throws {
        let end = input.count
        var index = scan(0, end, err: "/?#", stop: ":")
        if index >= 0 && at(index, end, ":") {
            if index == 0 { throw URISyntaxError("Expected scheme name") }
            if !Mask.alpha.matches(input[0].value) { throw URISyntaxError("Illegal character in scheme name") }
            try checkChars(1, index, Mask.scheme)
            scheme = substring(0, index)
            index += 1
            if at(index, end, "/") {
                index = try parseHierarchical(index, end)
            } else {
                let stop = scan(index, end, stop: "#")
                if stop <= index { throw URISyntaxError("Expected scheme-specific part") }
                try checkChars(index, stop, Mask.uric)
                opaquePart = substring(index, stop)
                index = stop
            }
        } else {
            index = try parseHierarchical(0, end)
        }
        if at(index, end, "#") {
            try checkChars(index + 1, end, Mask.uric)
            fragment = substring(index + 1, end)
            index = end
        }
        if index < end { throw URISyntaxError("Expected end of URI") }
    }

    private mutating func parseHierarchical(_ start: Int, _ end: Int) throws -> Int {
        var index = start
        if at(index, end, "/") && at(index + 1, end, "/") {
            index += 2
            let stop = scan(index, end, stop: "/?#")
            if stop > index {
                index = try parseAuthority(index, stop)
            } else if stop >= end {
                throw URISyntaxError("Expected authority")
            }
        }
        var stop = scan(index, end, stop: "?#")
        try checkChars(index, stop, Mask.path)
        path = substring(index, stop)
        index = stop
        if at(index, end, "?") {
            index += 1
            stop = scan(index, end, stop: "#")
            try checkChars(index, stop, Mask.uric)
            query = substring(index, stop)
            index = stop
        }
        return index
    }

    private mutating func parseAuthority(_ start: Int, _ end: Int) throws -> Int {
        var index = start
        var failure: Error?
        let serverChars: Bool
        if scan(start, end, stop: "]") > start {
            serverChars = try scan(start, end, Mask.serverPercent) == end
        } else {
            serverChars = try scan(start, end, Mask.server) == end
        }
        let regChars = try scan(start, end, Mask.regName) == end
        if regChars && !serverChars {
            authority = substring(start, end)
            return end
        }
        if serverChars {
            do {
                index = try parseServer(start, end)
                if index < end { throw URISyntaxError("Expected end of authority") }
                authority = substring(start, end)
            } catch {
                userInfo = nil
                host = nil
                port = -1
                failure = error
                index = start
            }
        }
        if index < end {
            if regChars {
                authority = substring(start, end)
            } else if let failure {
                throw failure
            } else {
                throw URISyntaxError("Illegal character in authority")
            }
        }
        return end
    }

    private mutating func parseServer(_ start: Int, _ end: Int) throws -> Int {
        var index = start
        var stop = scan(index, end, err: "/?#", stop: "@")
        if stop >= index && at(stop, end, "@") {
            try checkChars(index, stop, Mask.userInfo)
            userInfo = substring(index, stop)
            index = stop + 1
        }
        if at(index, end, "[") {
            index += 1
            stop = scan(index, end, err: "/?#", stop: "]")
            guard stop > index && at(stop, end, "]") else { throw URISyntaxError("Expected closing bracket") }
            let percent = scan(index, stop, stop: "%")
            try checkIPv6(index, percent)
            if percent < stop {
                if percent + 1 == stop { throw URISyntaxError("Scope id expected") }
                try checkChars(percent + 1, stop, Mask.scopeId)
            }
            host = substring(index - 1, stop + 1)
            index = stop + 1
        } else {
            stop = parseIPv4Address(index, end)
            if stop <= index { stop = try parseHostname(index, end) }
            index = stop
        }
        if at(index, end, ":") {
            index += 1
            stop = try scan(index, end, Mask.digit)
            if stop > index {
                guard let value = Int32(substring(index, stop)) else { throw URISyntaxError("Malformed port number") }
                port = Int(value)
                index = stop
            }
        }
        if index < end { throw URISyntaxError("Expected port number") }
        return index
    }

    /// RFC 2373 address syntax: hex groups of at most four digits, one "::" at most, optional IPv4 tail.
    private func checkIPv6(_ start: Int, _ end: Int) throws {
        let text = substring(start, end)
        guard try scan(start, end, Mask.ipv6) == end else { throw URISyntaxError("Malformed IPv6 address") }
        let halves = text.components(separatedBy: "::")
        guard halves.count <= 2 else { throw URISyntaxError("Malformed IPv6 address") }
        var groups = 0
        for (number, half) in halves.enumerated() where !half.isEmpty {
            let parts = half.split(separator: ":", omittingEmptySubsequences: false)
            for (position, part) in parts.enumerated() {
                let last = number == halves.count - 1 && position == parts.count - 1
                if last && part.contains(".") {
                    guard Parser.isIPv4(String(part)) else { throw URISyntaxError("Malformed IPv4 address") }
                    groups += 2
                } else {
                    guard (1...4).contains(part.count), part.allSatisfy(\.isHexDigit) else {
                        throw URISyntaxError("Malformed IPv6 address")
                    }
                    groups += 1
                }
            }
        }
        if halves.count == 2 ? groups > 7 : groups != 8 { throw URISyntaxError("Malformed IPv6 address") }
    }

    /// Four dot-separated decimal bytes (any number of digits, value at most 255).
    private static func isIPv4(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isASCII && $0.isNumber } && (Int(part).map { $0 <= 255 } ?? false)
        }
    }

    /// `parseIPv4Address`: the IPv4 host's end index, or -1 / `start` when this is not an IPv4 host.
    private mutating func parseIPv4Address(_ start: Int, _ end: Int) -> Int {
        var stop = start
        while stop < end && (Mask.digit.matches(input[stop].value) || input[stop] == ".") { stop += 1 }
        guard stop > start, Parser.isIPv4(substring(start, stop)) else { return -1 }
        if stop < end && input[stop] != ":" { return -1 }
        host = substring(start, stop)
        return stop
    }

    private mutating func parseHostname(_ start: Int, _ end: Int) throws -> Int {
        var index = start
        var label = -1
        repeat {
            var stop = try scan(index, end, Mask.alphanum)
            if stop <= index { break }
            label = index
            index = stop
            stop = try scan(index, end, Mask.alphanum | Mask.dash)
            if stop > index {
                if input[stop - 1] == "-" { throw URISyntaxError("Illegal character in hostname") }
                index = stop
            }
            stop = at(index, end, ".") ? index + 1 : index
            if stop <= index { break }
            index = stop
        } while index < end
        if index < end && !at(index, end, ":") { throw URISyntaxError("Illegal character in hostname") }
        if label < 0 { throw URISyntaxError("Expected hostname") }
        if label > start && !Mask.alpha.matches(input[label].value) { throw URISyntaxError("Illegal character in hostname") }
        host = substring(start, index)
        return index
    }
}
