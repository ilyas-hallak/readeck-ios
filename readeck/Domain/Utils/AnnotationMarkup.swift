import Foundation

/// How a highlight looks in the article HTML.
struct HighlightStyle: Equatable, Encodable {
    let id: String
    var color: String
    /// The empty `<rd-annotation data-annotation-note>` tag that stands for a note.
    var noteMarker: String?
}

/// Reads and edits the highlight markup the server renders into article HTML.
enum AnnotationMarkup {
    private static let openingTag = "<rd-annotation"
    private static let closingTag = "</rd-annotation>"

    /// The style of every highlight in `html` by ID. Multi paragraph highlights repeat an
    /// ID across several tags.
    static func styles(in html: String) -> [String: HighlightStyle] {
        var styles: [String: HighlightStyle] = [:]
        for part in html.components(separatedBy: openingTag).dropFirst() {
            let attributes = part.prefix { $0 != ">" }
            guard let id = value(of: "data-annotation-id-value", in: attributes) else { continue }
            var style = styles[id] ?? HighlightStyle(id: id, color: "")
            if value(of: "data-annotation-note", in: attributes) != nil {
                style.noteMarker = "\(openingTag)\(attributes)>\(closingTag)"
            } else {
                style.color = value(of: "data-annotation-color", in: attributes) ?? ""
            }
            styles[id] = style
        }
        return styles
    }

    /// The highlights that look different in `new`, or nil when more than their look changed
    /// and the article has to be rendered again.
    // swiftlint:disable:next discouraged_optional_collection - nil and empty mean different things
    static func restyledHighlights(from old: String, to new: String) -> [HighlightStyle]? {
        guard removingStyles(from: old) == removingStyles(from: new) else { return nil }
        let oldStyles = styles(in: old)
        return styles(in: new).values.filter { $0 != oldStyles[$0.id] }
    }

    /// Gives a highlight a new color and note, in the same markup the server renders.
    static func restylingAnnotation(_ annotation: Annotation, in html: String) -> String {
        let idAttribute = #"data-annotation-id-value="\#(annotation.id)""#
        let tagWithId = "\(openingTag)(?=[^>]*\\b\(NSRegularExpression.escapedPattern(for: idAttribute)))"
        let color = escapeAttribute(annotation.color)

        var result = html
            .replacingOccurrences(
                of: "\(tagWithId)(?=[^>]*\\bdata-annotation-note\\b)[^>]*>\(closingTag)",
                with: "",
                options: .regularExpression
            )
            .replacingOccurrences(
                of: "(\(tagWithId)[^>]*\\bdata-annotation-color=\")[^\"]*",
                with: "$1\(NSRegularExpression.escapedTemplate(for: color))",
                options: .regularExpression
            )

        if !annotation.note.isEmpty,
           let lastTag = result.range(of: idAttribute, options: .backwards),
           let end = result.range(of: closingTag, range: lastTag.upperBound..<result.endIndex) {
            let note = escapeAttribute(annotation.note)
            result.insert(
                contentsOf: #"\#(openingTag) \#(idAttribute) data-annotation-note="" title="\#(note)" data-annotation-color="\#(color)">\#(closingTag)"#,
                at: end.upperBound
            )
        }
        return result
    }

    /// Strips the `<rd-annotation>` wrapper tags for `id`, keeping their inner text, so a
    /// deleted highlight disappears from `html` immediately instead of waiting for the next
    /// server refresh. Multi paragraph highlights repeat the same ID across several tags, so
    /// every matching tag is unwrapped.
    static func removingAnnotation(id: String, from html: String) -> String {
        let escapedId = NSRegularExpression.escapedPattern(for: id)
        let pattern = "<rd-annotation\\b[^>]*\\bdata-annotation-id-value=\"\(escapedId)\"[^>]*>([\\s\\S]*?)</rd-annotation>"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return html }
        let range = NSRange(html.startIndex..., in: html)
        return regex.stringByReplacingMatches(in: html, range: range, withTemplate: "$1")
    }

    private static func removingStyles(from html: String) -> String {
        html
            .replacingOccurrences(
                of: "\(openingTag)(?=[^>]*\\bdata-annotation-note\\b)[^>]*>\(closingTag)",
                with: "",
                options: .regularExpression
            )
            .replacingOccurrences(
                of: "(\(openingTag)\\b[^>]*\\bdata-annotation-color=\")[^\"]*",
                with: "$1",
                options: .regularExpression
            )
    }

    private static func value(of name: String, in attributes: Substring) -> String? {
        guard let start = attributes.range(of: "\(name)=\"") else { return nil }
        return String(attributes[start.upperBound...].prefix { $0 != "\"" })
    }

    private static func escapeAttribute(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "'", with: "&#39;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&#34;")
            .replacingOccurrences(of: "\r", with: "&#13;")
    }
}
