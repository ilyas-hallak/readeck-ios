import Foundation

/// Finds the web links in pasted text, e.g. a list copied from a browser's tab group.
enum LinkExtractor {
    // Commas are valid inside a URL, so they only separate links when another one follows.
    // `](` is the middle of a Markdown link.
    private static let linkPattern = #"https?://(?:(?![,;|]+https?://|\]\()[^\s<>"])+"#
    private static let listSeparators = CharacterSet(charactersIn: ",;|")
    private static let sentencePunctuation: Set<Character> = [".", ",", ";", ":", "!", "?", "'", "|", "*", "”", "“", "’", "»", "…"]
    private static let brackets: [Character: Character] = [")": "(", "]": "[", "}": "{"]

    /// The http and https links in order of appearance, each one once.
    static func links(in text: String) -> [String] {
        var seen = Set<String>()
        return text
            .components(separatedBy: .newlines)
            .flatMap(links(inLine:))
            .filter { seen.insert(comparisonKey(for: $0)).inserted }
    }

    private static func links(inLine line: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: linkPattern, options: .caseInsensitive) else { return [] }
        let line = line.trimmingCharacters(in: .whitespaces)

        return regex.matches(in: line, range: NSRange(line.startIndex..., in: line)).compactMap { match in
            guard let range = Range(match.range, in: line) else { return nil }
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
