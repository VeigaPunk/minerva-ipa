import Foundation

/// Port of `com.minervaapk.download.DownloadNames`: a safe single-component filename from a catalog title.
public enum DownloadNames {
    /// The reason a title or extension cannot become a filename (Java `IllegalArgumentException` message).
    public struct Failure: Error, Equatable {
        public let message: String
    }

    // FAT and common filesystems limit a component to 255 bytes. Leave headroom for
    // collision suffixes; count UTF-8, not UTF-16.
    private static let maxBytes = 200
    private static let forbidden: Set<Unicode.Scalar> = Set("/\\:*?\"<>|%#".unicodeScalars)

    /// NFKC, separators/controls/format chars and path characters collapse to single spaces, leading and
    /// repeated dots drop, at most 200 UTF-8 bytes including the extension.
    public static func filename(_ title: String, _ fileExtension: String) throws -> String {
        if !(fileExtension == "epub" || fileExtension == "pdf") { throw Failure(message: "Unsupported file type.") }
        let source = title.precomposedStringWithCompatibilityMapping
        let limit = maxBytes - fileExtension.utf8.count - 1
        var stem = String.UnicodeScalarView()
        var bytes = 0
        var space = false
        for scalar in source.unicodeScalars {
            if JavaChar.isWhitespace(scalar) || JavaChar.isSpaceChar(scalar) || JavaChar.isISOControl(scalar.value)
                || JavaChar.isFormat(scalar) || forbidden.contains(scalar) {
                space = !stem.isEmpty
                continue
            }
            if scalar == "." && (stem.isEmpty || stem.last == ".") { continue }
            let width = scalar.utf8.count
            if bytes + (space ? 1 : 0) + width > limit { break }
            if space {
                stem.append(" ")
                bytes += 1
            }
            stem.append(scalar)
            bytes += width
            space = false
        }
        while let last = stem.last, last == "." || last == " " { stem.removeLast() }
        if stem.isEmpty { throw Failure(message: "This title cannot be used as a filename.") }
        return String(stem) + "." + fileExtension
    }
}
