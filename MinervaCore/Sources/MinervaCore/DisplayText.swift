import Foundation

/// Port of `com.minervaapk.data.DisplayText` plus the `java.lang.Character`/`String` predicates the port needs.
enum DisplayText {
    /// Collapses every run of whitespace/control characters to one space, trims, and drops bidi controls.
    static func clean(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        var space = false
        for scalar in text.unicodeScalars {
            let cp = scalar.value
            if JavaChar.isWhitespace(scalar) || JavaChar.isSpaceChar(scalar) || JavaChar.isISOControl(cp) {
                space = !out.isEmpty
            } else if !(cp >= 0x202A && cp <= 0x202E) && !(cp >= 0x2066 && cp <= 0x2069) {
                if space { out.append(" ") }
                out.append(scalar)
                space = false
            }
        }
        return String(out)
    }
}

/// `java.lang.Character` predicates over code points.
enum JavaChar {
    /// `Character.isSpaceChar`: Unicode space, line or paragraph separator.
    static func isSpaceChar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .spaceSeparator, .lineSeparator, .paragraphSeparator: return true
        default: return false
        }
    }

    /// `Character.isWhitespace`: separators except non-breaking ones, plus the ASCII/info-separator controls.
    static func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        let cp = scalar.value
        if (cp >= 0x09 && cp <= 0x0D) || (cp >= 0x1C && cp <= 0x1F) { return true }
        if cp == 0x00A0 || cp == 0x2007 || cp == 0x202F { return false }
        return isSpaceChar(scalar)
    }

    /// `Character.isISOControl`.
    static func isISOControl(_ cp: UInt32) -> Bool {
        cp <= 0x1F || (cp >= 0x7F && cp <= 0x9F)
    }

    static func isFormat(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.generalCategory == .format
    }
}

enum JavaString {
    /// `String.trim()`: strips leading and trailing chars at or below U+0020.
    static func trim(_ value: String) -> String {
        let scalars = value.unicodeScalars
        guard let first = scalars.firstIndex(where: { $0.value > 0x20 }) else { return "" }
        let last = scalars.lastIndex(where: { $0.value > 0x20 })!
        return String(scalars[first...last])
    }

    /// `URLEncoder.encode(value, "UTF-8")`: form encoding, space as '+', uppercase escapes.
    static func form(_ value: String) -> String {
        var out = ""
        out.reserveCapacity(value.utf8.count)
        for byte in value.utf8 {
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"),
                 UInt8(ascii: "."), UInt8(ascii: "-"), UInt8(ascii: "*"), UInt8(ascii: "_"):
                out.unicodeScalars.append(Unicode.Scalar(byte))
            case UInt8(ascii: " "):
                out.append("+")
            default:
                out.append("%")
                out.unicodeScalars.append(hexDigit(byte >> 4))
                out.unicodeScalars.append(hexDigit(byte & 0x0F))
            }
        }
        return out
    }

    static func hexDigit(_ nibble: UInt8) -> Unicode.Scalar {
        Unicode.Scalar(nibble < 10 ? UInt8(ascii: "0") + nibble : UInt8(ascii: "A") + nibble - 10)
    }

    /// `regionMatches(true, 0, prefix, 0, prefix.length())` for an ASCII `prefix`, using Android's
    /// per-char fold `toLowerCase(toUpperCase(c))`; the only non-ASCII chars folding into ASCII are listed.
    static func hasPrefixIgnoringCase(_ value: String, _ prefix: String) -> Bool {
        var units = value.utf16.makeIterator()
        for expected in prefix.utf16 {
            guard let unit = units.next() else { return false }
            if fold(unit) != fold(expected) { return false }
        }
        return true
    }

    /// `ascii.equalsIgnoreCase(value)` for an ASCII `ascii`.
    static func equalsIgnoreCase(_ ascii: String, _ value: String) -> Bool {
        value.utf16.count == ascii.utf16.count && hasPrefixIgnoringCase(value, ascii)
    }

    /// `String.startsWith`, code point by code point (Swift's `hasPrefix` compares grapheme clusters).
    static func startsWith(_ value: String, _ prefix: String) -> Bool {
        value.unicodeScalars.starts(with: prefix.unicodeScalars)
    }

    /// `String.endsWith`, code point by code point.
    static func endsWith(_ value: String, _ suffix: String) -> Bool {
        value.unicodeScalars.reversed().starts(with: suffix.unicodeScalars.reversed())
    }

    private static func fold(_ unit: UInt16) -> UInt16 {
        switch unit {
        case 0x41...0x5A: return unit + 0x20
        case 0x0130, 0x0131: return 0x69   // İ ı -> i
        case 0x017F: return 0x73           // ſ -> s
        case 0x212A: return 0x6B           // Kelvin sign -> k
        default: return unit
        }
    }

    /// Drops the first `count` UTF-16 units (Java `substring(count)`); `count` lands on an ASCII boundary here.
    static func dropUTF16(_ value: String, _ count: Int) -> String {
        let index = value.utf16.index(value.utf16.startIndex, offsetBy: count)
        return String(value.unicodeScalars[index...])
    }
}
