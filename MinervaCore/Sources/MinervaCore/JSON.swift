import Foundation

/// A decoded value with Android `org.json` typing: integers stay `Integer`/`Long`, `null` is `JSONObject.NULL`,
/// and unquoted literals become strings. JSONSerialization is avoided because its NSNumber/Bool bridging
/// differs between Darwin and Linux.
enum JSONValue {
    case null
    case bool(Bool)
    case int(Int32)
    case long(Int64)
    case double(Double)
    case string(String)
    case object(JSONObject)
    case array(JSONArray)
}

struct JSONObject {
    fileprivate(set) var values: [String: JSONValue] = [:]
    fileprivate(set) var order: [String] = []

    /// `new JSONObject(String)` on Android: the first value must be an object; trailing input is ignored.
    init(parsing text: String) throws {
        var tokener = JSONTokener(text)
        guard case .object(let object) = try tokener.nextValue() else { throw MalformedResponse("Expected a JSON object") }
        self = object
    }

    fileprivate init() {}

    /// `put(name, value)`: numbers must be finite; a repeated name replaces the earlier value.
    fileprivate mutating func put(_ name: String, _ value: JSONValue) throws {
        if case .double(let number) = value, !number.isFinite { throw MalformedResponse("Forbidden numeric value") }
        if values.updateValue(value, forKey: name) == nil { order.append(name) }
    }

    func opt(_ name: String) -> JSONValue? { values[name] }

    func optObject(_ name: String) -> JSONObject? {
        if case .object(let object)? = values[name] { return object }
        return nil
    }

    func optArray(_ name: String) -> JSONArray? {
        if case .array(let array)? = values[name] { return array }
        return nil
    }

    func getObject(_ name: String) throws -> JSONObject {
        guard let object = optObject(name) else { throw MalformedResponse("No JSONObject for \(name)") }
        return object
    }

    func getArray(_ name: String) throws -> JSONArray {
        guard let array = optArray(name) else { throw MalformedResponse("No JSONArray for \(name)") }
        return array
    }

    /// `isNull(name)`: absent or `JSONObject.NULL`.
    func isNull(_ name: String) -> Bool {
        switch values[name] {
        case nil, .null?: return true
        default: return false
        }
    }

    func optString(_ name: String, _ fallback: String) -> String {
        values[name].map(JSONValue.javaString) ?? fallback
    }

    func optLong(_ name: String, _ fallback: Int64) -> Int64 {
        values[name]?.javaLong ?? fallback
    }

    func optInt(_ name: String, _ fallback: Int32) -> Int32 {
        values[name]?.javaInt ?? fallback
    }
}

struct JSONArray {
    /// nil entries are Java nulls (from `[,]`), distinct from `JSONObject.NULL`.
    fileprivate(set) var values: [JSONValue?] = []

    var count: Int { values.count }

    func opt(_ index: Int) -> JSONValue? {
        index >= 0 && index < values.count ? values[index] : nil
    }

    func optObject(_ index: Int) -> JSONObject? {
        if case .object(let object)? = opt(index) { return object }
        return nil
    }

    func optArray(_ index: Int) -> JSONArray? {
        if case .array(let array)? = opt(index) { return array }
        return nil
    }

    func optInt(_ index: Int, _ fallback: Int32) -> Int32 {
        opt(index)?.javaInt ?? fallback
    }
}

extension JSONValue {
    /// `JSON.toString`: `String.valueOf` of the stored Java object.
    static func javaString(_ value: JSONValue) -> String {
        switch value {
        case .null: return "null"
        case .bool(let flag): return flag ? "true" : "false"
        case .int(let number): return String(number)
        case .long(let number): return String(number)
        case .double(let number): return JSONValue.javaDouble(number)
        case .string(let text): return text
        case .object(let object):
            return "{" + object.order.map { quote($0) + ":" + serialized(object.values[$0]!) }.joined(separator: ",") + "}"
        case .array(let array):
            return "[" + array.values.map { $0.map(serialized) ?? "null" }.joined(separator: ",") + "]"
        }
    }

    private static func serialized(_ value: JSONValue) -> String {
        if case .string(let text) = value { return quote(text) }
        return javaString(value)
    }

    private static func quote(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// `Double.toString` for finite values: plain notation in [1e-3, 1e7), else computerized scientific notation.
    private static func javaDouble(_ number: Double) -> String {
        let magnitude = Swift.abs(number)
        if magnitude == 0 || (magnitude >= 1e-3 && magnitude < 1e7) {
            let text = "\(number)"
            return text.contains(".") ? text : text + ".0"
        }
        let parts = "\(number)".lowercased().split(separator: "e")
        var mantissa = String(parts[0])
        if !mantissa.contains(".") { mantissa += ".0" }
        let exponent = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        return mantissa + "E" + String(exponent)
    }

    /// `JSON.toLong`: Long as-is, other numbers by `longValue()`, strings through `(long) Double.parseDouble`.
    var javaLong: Int64? {
        switch self {
        case .int(let number): return Int64(number)
        case .long(let number): return number
        case .double(let number): return JSONValue.saturatingLong(number)
        case .string(let text): return JSONNumber.parseDouble(text).map(JSONValue.saturatingLong)
        default: return nil
        }
    }

    /// `JSON.toInteger`: Integer as-is, Long by wrapping `intValue()`, doubles and numeric strings by `(int)` cast.
    var javaInt: Int32? {
        switch self {
        case .int(let number): return number
        case .long(let number): return Int32(truncatingIfNeeded: number)
        case .double(let number): return JSONValue.saturatingInt(number)
        case .string(let text): return JSONNumber.parseDouble(text).map(JSONValue.saturatingInt)
        default: return nil
        }
    }

    private static func saturatingLong(_ number: Double) -> Int64 {
        if number.isNaN { return 0 }
        if number >= 9.223372036854775807e18 { return .max }
        if number <= -9.223372036854775808e18 { return .min }
        return Int64(number)
    }

    private static func saturatingInt(_ number: Double) -> Int32 {
        if number.isNaN { return 0 }
        if number >= Double(Int32.max) { return .max }
        if number <= Double(Int32.min) { return .min }
        return Int32(number)
    }
}

/// `Long.parseLong` and `Double.parseDouble` grammars (ASCII digits).
enum JSONNumber {
    static func parseLong(_ text: Substring, radix: Int64) -> Int64? {
        var digits = text[...]
        var negative = false
        if let sign = digits.first, sign == "-" || sign == "+" {
            negative = sign == "-"
            digits = digits.dropFirst()
        }
        guard !digits.isEmpty else { return nil }
        var value: Int64 = 0
        for scalar in digits.unicodeScalars {
            guard let digit = digitValue(scalar), digit < radix else { return nil }
            let (shifted, overflowShift) = value.multipliedReportingOverflow(by: radix)
            let (next, overflowAdd) = negative ? shifted.subtractingReportingOverflow(digit) : shifted.addingReportingOverflow(digit)
            if overflowShift || overflowAdd { return nil }
            value = next
        }
        return value
    }

    private static func digitValue(_ scalar: Unicode.Scalar) -> Int64? {
        switch scalar.value {
        case 0x30...0x39: return Int64(scalar.value - 0x30)
        case 0x41...0x5A: return Int64(scalar.value - 0x41 + 10)
        case 0x61...0x7A: return Int64(scalar.value - 0x61 + 10)
        default: return nil
        }
    }

    /// `Double.parseDouble`: Java-trimmed decimal or NaN/Infinity, optional f/F/d/D suffix.
    static func parseDouble(_ raw: String) -> Double? {
        var text = Substring(JavaString.trim(raw))
        var negative = false
        if let sign = text.first, sign == "-" || sign == "+" {
            negative = sign == "-"
            text = text.dropFirst()
        }
        if text == "NaN" { return .nan }
        if text == "Infinity" { return negative ? -.infinity : .infinity }
        if let last = text.last, "fFdD".contains(last) { text = text.dropLast() }
        let scalars = Array(text.unicodeScalars)
        var index = 0
        func digits() -> Int {
            let start = index
            while index < scalars.count, scalars[index].value >= 0x30 && scalars[index].value <= 0x39 { index += 1 }
            return index - start
        }
        var mantissa = digits()
        if index < scalars.count, scalars[index] == "." {
            index += 1
            mantissa += digits()
        }
        guard mantissa > 0 else { return nil }
        if index < scalars.count, scalars[index] == "e" || scalars[index] == "E" {
            index += 1
            if index < scalars.count, scalars[index] == "+" || scalars[index] == "-" { index += 1 }
            guard digits() > 0 else { return nil }
        }
        guard index == scalars.count, let value = Double(String(text)) else { return nil }
        return negative ? -value : value
    }
}

/// Port of Android's lenient `org.json.JSONTokener` (comments, single quotes, unquoted literals, `=`/`=>`, `;`).
/// Containers are tracked on an explicit stack instead of recursion: Swift concurrency threads have small
/// stacks, and a deeply nested body must be rejected, never crash the app.
private struct JSONTokener {
    private let input: [UInt16]
    private var position = 0
    /// Java reports absurd nesting as unreadable once its stack overflows; releasing a nested value is recursive
    /// in Swift, so nesting is capped far above any catalog response.
    private static let maxDepth = 512

    /// An open container waiting for its next value.
    private enum Frame {
        case object(JSONObject, name: String)
        case array(JSONArray)
    }

    init(_ text: String) {
        var units = Array(text.utf16)
        if units.first == 0xFEFF { units.removeFirst() }
        input = units
    }

    /// `nextValue()`, with `readObject`/`readArray` unrolled onto `stack`.
    mutating func nextValue() throws -> JSONValue {
        var stack: [Frame] = []
        while true {
            var value: JSONValue
            guard let char = try nextClean() else { throw MalformedResponse("End of input") }
            switch char {
            case 0x7B:
                // Peek to see if this is the empty object.
                let first = try nextClean()
                if first == 0x7D {
                    value = .object(JSONObject())
                } else {
                    if first != nil { position -= 1 }
                    try push(.object(JSONObject(), name: try readName()), &stack)
                    continue
                }
            case 0x5B:
                var array = JSONArray()
                if try startElement(&array, trailingSeparator: false) {
                    try push(.array(array), &stack)
                    continue
                }
                value = .array(array)
            case 0x27, 0x22:
                value = .string(try nextString(quote: char))
            default:
                position -= 1
                value = try readLiteral()
            }
            // Hand the finished value to its container; a container that closes becomes the next finished value.
            deliver: while true {
                guard let frame = stack.popLast() else { return value }
                switch frame {
                case .object(var object, let name):
                    try object.put(name, value)
                    switch try nextClean() {
                    case 0x7D:
                        value = .object(object)
                        continue deliver
                    case 0x3B, 0x2C:
                        stack.append(.object(object, name: try readName()))
                    default:
                        throw MalformedResponse("Unterminated object")
                    }
                case .array(var array):
                    array.values.append(value)
                    switch try nextClean() {
                    case 0x5D:
                        value = .array(array)
                        continue deliver
                    case 0x2C, 0x3B:
                        if try startElement(&array, trailingSeparator: true) {
                            stack.append(.array(array))
                        } else {
                            value = .array(array)
                            continue deliver
                        }
                    default:
                        throw MalformedResponse("Unterminated array")
                    }
                }
                break deliver
            }
        }
    }

    /// Opens a nested container.
    private func push(_ frame: Frame, _ stack: inout [Frame]) throws {
        if stack.count == JSONTokener.maxDepth { throw MalformedResponse("Nesting too deep") }
        stack.append(frame)
    }

    /// readObject's name and separator. A container where a name belongs fails like Java's type check.
    private mutating func readName() throws -> String {
        guard let char = try nextClean() else { throw MalformedResponse("End of input") }
        let name: String
        switch char {
        case 0x7B, 0x5B:
            throw MalformedResponse("Names must be strings")
        case 0x27, 0x22:
            name = try nextString(quote: char)
        default:
            position -= 1
            guard case .string(let literal) = try readLiteral() else { throw MalformedResponse("Names must be strings") }
            name = literal
        }
        let separator = try nextClean()
        if separator != 0x3A && separator != 0x3D { throw MalformedResponse("Expected ':' after \(name)") }
        if position < input.count && input[position] == 0x3E { position += 1 }
        return name
    }

    /// readArray's loop head: true when an element value follows, false when the array closed.
    /// A separator without a value first means a null element.
    private mutating func startElement(_ array: inout JSONArray, trailingSeparator: Bool) throws -> Bool {
        var trailing = trailingSeparator
        while true {
            switch try nextClean() {
            case nil:
                throw MalformedResponse("Unterminated array")
            case 0x5D:
                if trailing { array.values.append(nil) }
                return false
            case 0x2C, 0x3B:
                array.values.append(nil)
                trailing = true
            default:
                position -= 1
                return true
            }
        }
    }

    /// `nextCleanInternal`: skips whitespace and `/* */`, `//`, `#` comments; nil at end of input.
    private mutating func nextClean() throws -> UInt16? {
        while position < input.count {
            let char = input[position]
            position += 1
            switch char {
            case 0x09, 0x20, 0x0A, 0x0D:
                continue
            case 0x2F:
                if position == input.count { return char }
                switch input[position] {
                case 0x2A:
                    position += 1
                    guard let end = indexOfCommentEnd(from: position) else { throw MalformedResponse("Unterminated comment") }
                    position = end + 2
                case 0x2F:
                    position += 1
                    skipToEndOfLine()
                default:
                    return char
                }
            case 0x23:
                skipToEndOfLine()
            default:
                return char
            }
        }
        return nil
    }

    private func indexOfCommentEnd(from start: Int) -> Int? {
        var index = start
        while index + 1 < input.count {
            if input[index] == 0x2A && input[index + 1] == 0x2F { return index }
            index += 1
        }
        return nil
    }

    private mutating func skipToEndOfLine() {
        while position < input.count {
            let char = input[position]
            position += 1
            if char == 0x0D || char == 0x0A { break }
        }
    }

    private mutating func nextString(quote: UInt16) throws -> String {
        var units: [UInt16] = []
        while position < input.count {
            let char = input[position]
            position += 1
            if char == quote { return String(decoding: units, as: UTF16.self) }
            if char == 0x5C {
                if position == input.count { throw MalformedResponse("Unterminated escape sequence") }
                units.append(try readEscape())
            } else {
                units.append(char)
            }
        }
        throw MalformedResponse("Unterminated string")
    }

    private mutating func readEscape() throws -> UInt16 {
        let escaped = input[position]
        position += 1
        switch escaped {
        case 0x75:
            if position + 4 > input.count { throw MalformedResponse("Unterminated escape sequence") }
            let hex = String(decoding: input[position..<(position + 4)], as: UTF16.self)
            position += 4
            // Integer.parseInt(hex, 16) accepts a sign; the cast to char keeps the low 16 bits.
            guard let value = JSONNumber.parseLong(Substring(hex), radix: 16) else {
                throw MalformedResponse("Invalid escape sequence")
            }
            return UInt16(truncatingIfNeeded: value)
        case 0x74: return 0x09
        case 0x62: return 0x08
        case 0x6E: return 0x0A
        case 0x72: return 0x0D
        case 0x66: return 0x0C
        default: return escaped
        }
    }

    private mutating func readLiteral() throws -> JSONValue {
        let start = position
        let excluded: Set<UInt16> = Set("{}[]/\\:,=;# \t\u{0C}\r\n".utf16)
        while position < input.count && !excluded.contains(input[position]) { position += 1 }
        let literal = String(decoding: input[start..<position], as: UTF16.self)
        if literal.isEmpty { throw MalformedResponse("Expected literal value") }
        if JavaString.equalsIgnoreCase("null", literal) { return .null }
        if JavaString.equalsIgnoreCase("true", literal) { return .bool(true) }
        if JavaString.equalsIgnoreCase("false", literal) { return .bool(false) }
        if !literal.contains(".") {
            var number = Substring(literal)
            var radix: Int64 = 10
            if number.hasPrefix("0x") || number.hasPrefix("0X") {
                number = number.dropFirst(2)
                radix = 16
            } else if number.hasPrefix("0") && number.count > 1 {
                number = number.dropFirst()
                radix = 8
            }
            if let value = JSONNumber.parseLong(number, radix: radix) {
                if let small = Int32(exactly: value) { return .int(small) }
                return .long(value)
            }
        }
        if let value = JSONNumber.parseDouble(literal) { return .double(value) }
        return .string(literal)
    }
}
