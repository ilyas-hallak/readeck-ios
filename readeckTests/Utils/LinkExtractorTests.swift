import Testing
@testable import readeck

@Suite("LinkExtractor Tests")
struct LinkExtractorTests {
    @Test("Finds links however they are separated", arguments: [
        "https://a.com/1\nhttps://b.com/2\nhttps://c.com/3",
        "https://a.com/1\r\nhttps://b.com/2\r\n\r\nhttps://c.com/3\r\n",
        "https://a.com/1 https://b.com/2\thttps://c.com/3",
        "https://a.com/1,https://b.com/2, https://c.com/3,",
        "https://a.com/1; https://b.com/2;https://c.com/3",
        "Read https://a.com/1, then (https://b.com/2) and finally https://c.com/3!",
        "- [A](https://a.com/1)\n- [https://b.com/2](https://b.com/2)\n- <https://c.com/3>",
        "<a href=\"https://a.com/1\">A</a> \"https://b.com/2\" “https://c.com/3”",
        "`https://a.com/1` `https://b.com/2` ‚https://c.com/3‘",
        "https://a.com/1、https://b.com/2、https://c.com/3、"
    ])
    func separators(text: String) {
        #expect(LinkExtractor.links(in: text) == ["https://a.com/1", "https://b.com/2", "https://c.com/3"])
    }

    @Test("Finds nothing in text without a web link", arguments: [
        "", "  \n ", "just text", "example.com", "ftp://a.com/file", "https://", "mailto:a@b.com"
    ])
    func noLinks(text: String) {
        #expect(LinkExtractor.links(in: text).isEmpty)
    }

    @Test("Counts duplicates once and keeps the first spelling")
    func duplicates() {
        let text = "https://a.com https://b.com/x\nHTTPS://A.com/ https://b.com/X https://a.com"
        #expect(LinkExtractor.links(in: text) == ["https://a.com", "https://b.com/x", "https://b.com/X"])
    }

    @Test("Keeps characters that belong to the URL", arguments: [
        "https://en.wikipedia.org/wiki/Swift_(bird)",
        "https://example.com/a,b,c?x=1;2&y=[3]#part-2",
        "https://web.archive.org/web/2020/https://example.com/",
        "https://example.com/caf%C3%A9",
        "https://example.com/straße",
        "http://192.168.1.2:8080/x",
        "http://[::1]:8080/x"
    ])
    func keepsURLCharacters(link: String) {
        #expect(LinkExtractor.links(in: "See \(link), please") == [link])
        #expect(LinkExtractor.links(in: link) == [link])
    }

    @Test("Strips a trailing dot in a sentence but not from a link on its own line")
    func trailingDot() {
        #expect(LinkExtractor.links(in: "See https://a.com/Inc.") == ["https://a.com/Inc"])
        #expect(LinkExtractor.links(in: "https://a.com/Inc.\nhttps://b.com") == ["https://a.com/Inc.", "https://b.com"])
    }

    @Test("Text that starts with its only link is taken as it is", arguments: [
        "https://a.com/foo bar",
        "https://a.com/x;",
        "https://a.com/login?urls=https://x.com,https://y.com"
    ])
    func singleLink(text: String) {
        #expect(LinkExtractor.links(in: " \(text)\n") == [text])
    }

    @Test("A list inside a parameter stays in one piece next to other links")
    func listInParameter() {
        let first = "https://a.com/login?urls=https://x.com,https://y.com"
        #expect(LinkExtractor.links(in: "\(first), https://b.com/2") == [first, "https://b.com/2"])
    }

    @Test("Finds lines that look like an address without a link", arguments: [
        "example.com/2", "www.example.com", "example.com:8080/x?y=1", "192.168.1.2:8080/x", "htps://a.com/2", "münchen.de",
        "- example.com/2", "* example.com/2", "• example.com/2", "1. example.com/2", "2) example.com/2", "(example.com/2)", "- <example.com/2>",
        "https//a.com/x", "https:/a.com/x", "http:a.com/x", "localhost:8080/x"
    ])
    func unrecognizedLines(line: String) {
        #expect(LinkExtractor.unrecognizedLines(in: "https://a.com/1\n \(line)\nhttps://b.com/3") == [line])
    }

    @Test("Ignores lines that are plain text", arguments: [
        "", "Links", "See example.com for more", "3.14", "12.30", "me@example.com", "End.", "- Milk", "1. Milk", "(end)", "and/or", "http/2", "localhost", "- https://c.com/4"
    ])
    func plainLines(line: String) {
        #expect(LinkExtractor.unrecognizedLines(in: "https://a.com/1\n\(line)").isEmpty)
    }
}
