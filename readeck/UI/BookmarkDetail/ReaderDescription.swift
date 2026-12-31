import Foundation

/// Prepares a bookmark's description for the reader's header.
enum ReaderDescription {
    /// Shorter descriptions appear in an article by chance.
    private static let minimumRepetitionLength = 40
    /// How far into the article a repeated description counts, in bytes of text.
    private static let openingLength = 2000

    /// The description as plain text, or nil if there is none or it only repeats the
    /// article's opening, which Readeck uses for pages without a description.
    static func text(for description: String, articleHTML: String) -> String? {
        let text = plainText(description)
        guard !text.isEmpty, !repeatsOpening(text, of: articleHTML) else { return nil }
        return text
    }

    private static func plainText(_ description: String) -> String {
        // Parsing plain text as HTML would swallow its line breaks.
        let hasMarkup = description.range(of: "<[a-zA-Z/!][^>]*>|&#?[a-zA-Z0-9]+;", options: .regularExpression) != nil
        return (hasMarkup ? description.stripHTML : description)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func repeatsOpening(_ text: String, of articleHTML: String) -> Bool {
        let needle = lettersAndDigits(text)
        guard needle.count >= minimumRepetitionLength else { return false }
        let opening = openingText(of: articleHTML, length: openingLength + 2 * text.utf8.count)
        return lettersAndDigits(opening).contains(needle)
    }

    /// Stops early and skips tags bytewise, because cached articles carry images of several MB in them.
    private static func openingText(of html: String, length: Int) -> String {
        var bytes: [UInt8] = []
        var isInTag = false
        for byte in html.utf8 {
            switch byte {
            case UInt8(ascii: "<"): isInTag = true
            case UInt8(ascii: ">"): isInTag = false
            default: if !isInTag { bytes.append(byte) }
            }
            if bytes.count >= length { break }
        }
        // The cut may split a character, the failable initializer would then return nothing.
        // swiftlint:disable:next optional_data_string_conversion
        return String(decoding: bytes, as: UTF8.self)
            .replacingOccurrences(of: "&#?[a-zA-Z0-9]+;", with: "", options: .regularExpression)
    }

    private static func lettersAndDigits(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}
