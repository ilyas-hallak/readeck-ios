import Foundation

/// Finds the web links in pasted text, e.g. a list copied from a browser's tab group.
enum LinkExtractor {
    // Commas are valid inside a URL, so they only separate links when another one follows.
    // A link given as a parameter can be a comma separated list itself, it stays in one piece.
    // `](` is the middle of a Markdown link.
    private static let linkPattern = #"https?://(?:(?:(?![,;|、]+https?://|\]\()[^\s<>"`])*?[?&][^\s<>"`=&,;|]*="#
        + #"https?://(?:(?![;|、]+https?://|\]\()[^\s<>"`])+|(?:(?![,;|、]+https?://|\]\()[^\s<>"`])+)"#
    private static let linkRegex = try? NSRegularExpression(pattern: linkPattern, options: .caseInsensitive)
    /// One word with a scheme, a misspelled `https`, a domain, `localhost` with a port or an IP address.
    private static let addressPattern = "^(?:" + [
        #"\S*://\S*"#,
        #"h[tps]{2,5}[:;/]+\S+\.\S+"#,
        #"(?:[\p{L}\p{N}-]+(?:\.[\p{L}\p{N}-]+)*\.(?:\p{L}{2,}|xn--[a-z0-9-]+)(?::\d+)?|localhost:\d+|\d{1,3}(?:\.\d{1,3}){3}(?::\d+)?)(?:[/?#]\S*)?[,;]*"#
    ].joined(separator: "|") + ")$"
    private static let listMarkerPattern = #"^(?:[-–*+•]|\d+[.)])\s+"#
    private static let enclosingCharacters = CharacterSet(charactersIn: "()[]{}<>\"'`")
    private static let listSeparators = CharacterSet(charactersIn: ",;|、")
    private static let sentencePunctuation: Set<Character> = [
        ".", ",", ";", ":", "!", "?", "'", "|", "*", "”", "“", "’", "‘", "»", "…", "、"
    ]
    private static let brackets: [Character: Character] = [")": "(", "]": "[", "}": "{"]

    /// The http and https links in order of appearance, each one once.
    static func links(in text: String) -> [String] {
        if let link = singleLink(in: text) { return [link] }
        var seen = Set<String>()
        return text
            .components(separatedBy: .newlines)
            .flatMap(links(inLine:))
            .filter { seen.insert(comparisonKey(for: $0)).inserted }
    }

    /// Lines that look like an address but hold no link, e.g. `example.com/article`.
    static func unrecognizedLines(in text: String) -> [String] {
        text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { looksLikeAddress($0) && links(inLine: $0).isEmpty }
    }

    private static func looksLikeAddress(_ line: String) -> Bool {
        line
            .replacingOccurrences(of: listMarkerPattern, with: "", options: .regularExpression)
            .trimmingCharacters(in: enclosingCharacters)
            .range(of: addressPattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Text that starts with its only link is taken as it is, spaces and punctuation included.
    private static func singleLink(in text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let found = matches(in: text)
        guard found.count == 1, found[0].lowerBound == text.startIndex,
              !text.contains(where: \.isNewline),
              URL(string: text)?.host() != nil else { return nil }
        return text
    }

    private static func matches(in text: String) -> [Range<String.Index>] {
        let range = NSRange(text.startIndex..., in: text)
        return linkRegex?.matches(in: text, range: range).compactMap { Range($0.range, in: text) } ?? []
    }

    private static func links(inLine line: String) -> [String] {
        let line = line.trimmingCharacters(in: .whitespaces)

        return matches(in: line).compactMap { range in
            // A link alone on its line is meant as it is, a trailing dot can belong to it.
            let link = range == line.startIndex..<line.endIndex
                ? String(line[range]).trimmingCharacters(in: listSeparators)
                : withoutTrailingPunctuation(String(line[range]))
            return URL(string: link)?.host() == nil ? nil : link
        }
    }

    private static func withoutTrailingPunctuation(_ link: String) -> String {
        var link = link
        while let last = link.last {
            let isUnmatchedBracket = brackets[last].map { opening in
                link.count { $0 == last } > link.count { $0 == opening }
            } ?? false
            guard sentencePunctuation.contains(last) || isUnmatchedBracket else { break }
            link.removeLast()
        }
        return link
    }

    /// Scheme and host ignore case, and an empty path equals "/".
    private static func comparisonKey(for link: String) -> String {
        guard var components = URLComponents(string: link) else { return link }
        components.scheme = components.scheme?.lowercased()
        components.host = components.host?.lowercased()
        if components.path.isEmpty { components.path = "/" }
        return components.string ?? link
    }
}
