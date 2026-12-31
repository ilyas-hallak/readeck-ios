import Foundation
import Testing
@testable import readeck

@Suite("ReaderDescription")
@MainActor
struct ReaderDescriptionTests {
    private let opening = "The quick brown fox jumps over the lazy dog, and the dog doesn't mind at all."

    @Test("Shows a description of its own")
    func ownDescription() {
        #expect(ReaderDescription.text(for: "A story about animals", articleHTML: "<p>\(opening)</p>") == "A story about animals")
    }

    @Test("Hides a description that repeats the article's opening, also a shortened one", arguments: [
        "The quick brown fox jumps over the lazy dog, and the dog doesn't mind at all.",
        "The quick  brown fox jumps over the lazy dog, and the dog doe…"
    ])
    func repeatedOpening(description: String) {
        let html = "<h1>Title</h1><p>The quick <b>brown</b> fox jumps over the lazy dog, and the dog doesn&#39;t mind at all. More.</p>"
        #expect(ReaderDescription.text(for: description, articleHTML: html) == nil)
    }

    @Test("Skips embedded images on the way to the first paragraph")
    func embeddedImage() {
        let html = "<img src=\"data:image/png;base64,\(String(repeating: "A", count: 100_000))\"><p>\(opening)</p>"
        #expect(ReaderDescription.text(for: opening, articleHTML: html) == nil)
    }

    @Test("A short description may appear in the article")
    func shortDescription() {
        #expect(ReaderDescription.text(for: "The quick brown fox", articleHTML: "<p>\(opening)</p>") == "The quick brown fox")
    }

    @Test("Turns HTML into text and keeps line breaks of plain text", arguments: [
        ("A <b>bold</b> claim &amp; more", "A bold claim & more"),
        ("one\n\ntwo", "one\n\ntwo"),
        ("5 < 6 & 7 > 3", "5 < 6 & 7 > 3"),
        ("if a<b && c>d or a<b and c>d", "if a<b && c>d or a<b and c>d"),
        ("one\n<a href=\"https://example.com/?a=1&amp;b=2\">two</a>\nthree", "one\ntwo\nthree"),
        ("<p>one</p><p>two<br/>three</p>", "one\ntwo\nthree"),
        ("&lt;b&gt; &amp;lt; it&#39;s &hellip;", "<b> &lt; it's …"),
        ("&#x1F600; &#150; &ntilde; &unknown;", "😀 – ñ &unknown;"),
        ("one  </p>\n\n <p class=\"a\">  two", "one\ntwo")
    ])
    func plainText(description: String, expected: String) {
        #expect(ReaderDescription.text(for: description, articleHTML: "") == expected)
    }

    @Test("Stays fast with long whitespace runs and many entities", arguments: [
        String(repeating: " ", count: 20_000),
        "<p" + String(repeating: " ", count: 20_000),
        String(repeating: "<p a=", count: 5_000),
        String(repeating: "&eacute;&#233;&ntilde;", count: 500)
    ])
    func longInput(input: String) {
        let elapsed = ContinuousClock().measure {
            _ = ReaderDescription.text(for: "one" + input + "two", articleHTML: "")
        }
        #expect(elapsed < .seconds(1))
    }

    @Test("Nothing to show for an empty description", arguments: ["", " \n", "<p></p>"])
    func empty(description: String) {
        #expect(ReaderDescription.text(for: description, articleHTML: "") == nil)
    }
}
