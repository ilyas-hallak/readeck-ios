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
        description
            .replacingOccurrences(of: tag("br"), with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: tag("p|div|li|ul|ol|blockquote|h[1-6]"), with: blockEdge, options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "(?<!\\s)\\s*+\(blockEdge)[\\s\(blockEdge)]*+", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: tag("a|b|i|u|em|strong|small|span|code|sub|sup|img"), with: "", options: [.regularExpression, .caseInsensitive])
            .decodingEntities
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Stands for the start or end of a block until the whitespace around it is folded.
    private static let blockEdge = "\u{1}"

    /// Matches only known tags with proper attributes, a comparison like `a<b && c>d` stays.
    /// Nothing in it is retried, or long whitespace runs would freeze the reader.
    private static func tag(_ names: String) -> String {
        "</?(\(names))(\\s++[a-z-]++\\s*+=\\s*+(\"[^\"]*+\"|'[^']*+'|[^\\s\"'<>]++))*+\\s*+/?>"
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

private extension String {
    /// The usual entities. The HTML parser knows all of them, but takes a millisecond for each.
    static let commonEntities = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}",
        "hellip": "…", "ndash": "\u{2013}", "mdash": "\u{2014}", "bull": "•", "middot": "·",
        "lsquo": "‘", "rsquo": "’", "sbquo": "‚", "ldquo": "“", "rdquo": "”", "bdquo": "„",
        "laquo": "«", "raquo": "»", "auml": "ä", "ouml": "ö", "uuml": "ü", "szlig": "ß",
        "Auml": "Ä", "Ouml": "Ö", "Uuml": "Ü", "aring": "å", "Aring": "Å", "eacute": "é"
    ]

    /// One by one, because parsing the whole text as HTML would swallow its line breaks.
    var decodingEntities: String {
        var known = Self.commonEntities
        return replacing(/&(#[0-9]+|#x[0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);/) { match in
            let name = String(match.output.1)
            let text = known[name] ?? name.numericEntity ?? String(match.output.0).stripHTML
            known[name] = text
            return text
        }
    }

    /// Control codes are left to the parser, browsers read some of them as Windows-1252.
    var numericEntity: String? {
        let code = hasPrefix("#x") ? UInt32(dropFirst(2), radix: 16) : UInt32(dropFirst())
        guard hasPrefix("#"), let code, code < 128 ? code >= 32 : code >= 160 else { return nil }
        return Unicode.Scalar(code).map { String(Character($0)) }
    }
}
