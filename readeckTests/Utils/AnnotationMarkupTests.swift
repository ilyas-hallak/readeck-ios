import Testing
@testable import readeck

@Suite("AnnotationMarkup Tests")
struct AnnotationMarkupTests {

    /// Markup as Readeck 0.23.6 renders it.
    private let markedUp = """
    <p>Par<rd-annotation id="annotation-a" data-annotation-id-value="a" data-annotation-color="green">two</rd-annotation></p>\
    <p><rd-annotation data-annotation-id-value="a" data-annotation-color="green">bol</rd-annotation>\
    <rd-annotation data-annotation-id-value="a" data-annotation-note="" title="a &lt;b&gt; &amp; &#34;q&#34; &#39;x&#39;\n2 ü" data-annotation-color="green"></rd-annotation>d</p>\
    <p><rd-annotation id="annotation-b" data-annotation-id-value="b" data-annotation-color="none">other</rd-annotation></p>
    """

    @Test("Reads color and note of each highlight once, even when it spans several tags")
    func readsStyles() {
        let styles = AnnotationMarkup.styles(in: markedUp)

        #expect(styles.keys.sorted() == ["a", "b"])
        #expect(styles["a"]?.color == "green")
        #expect(styles["a"]?.noteMarker?.contains("data-annotation-note") == true)
        #expect(styles["b"] == HighlightStyle(id: "b", color: "none", noteMarker: nil))
    }

    @Test("Finds nothing in HTML without highlights")
    func noHighlights() {
        #expect(AnnotationMarkup.styles(in: #"<p data-annotation-id-value="x">plain</p>"#).isEmpty)
    }

    @Test("Removing and adding a note gives the same markup as the server")
    func restylingMatchesServerMarkup() {
        let note = "a <b> & \"q\" 'x'\n2 ü"

        let without = AnnotationMarkup.restyling(HighlightStyle(.stub(id: "a", color: "red")), in: markedUp)
        let restored = AnnotationMarkup.restyling(HighlightStyle(.stub(id: "a", color: "green", note: note)), in: without)

        #expect(!without.contains("data-annotation-note"))
        #expect(!without.contains("green"))
        #expect(without.contains(#"data-annotation-color="none">other"#))
        #expect(restored == markedUp)
    }

    @Test("A note cannot break out of the markup", arguments: [
        #""></rd-annotation><script>alert(1)</script>"#, "$1 \\0 `${x}`", "</script>"
    ])
    func escapesNote(note: String) {
        let result = AnnotationMarkup.restyling(HighlightStyle(.stub(id: "b", color: "blue", note: note)), in: markedUp)

        #expect(!result.contains("<script>"))
        #expect(!result.contains("</script>"))
        #expect(AnnotationMarkup.removingAnnotation(id: "b", from: result).hasSuffix("<p>other</p>"))
    }

    @Test("Only the restyled highlight is reported")
    func reportsRestyledHighlights() {
        let new = AnnotationMarkup.restyling(HighlightStyle(.stub(id: "b", color: "blue")), in: markedUp)

        #expect(AnnotationMarkup.restyledHighlights(from: markedUp, to: new) == [HighlightStyle(id: "b", color: "blue")])
        #expect(AnnotationMarkup.restyledHighlights(from: markedUp, to: markedUp)?.isEmpty == true)
    }

    @Test("A new or removed highlight needs a new rendering")
    func detectsOtherChanges() {
        let removed = AnnotationMarkup.removingAnnotation(id: "b", from: markedUp)

        #expect(AnnotationMarkup.restyledHighlights(from: markedUp, to: removed) == nil)
        #expect(AnnotationMarkup.restyledHighlights(from: removed, to: markedUp) == nil)
    }

    @Test("Unwraps a single highlight span, keeping its text")
    func removesSingleSpan() {
        let html = #"<p><rd-annotation data-annotation-id-value="a">hello</rd-annotation> world</p>"#

        #expect(AnnotationMarkup.removingAnnotation(id: "a", from: html) == "<p>hello world</p>")
    }

    @Test("Unwraps every tag of a multi paragraph highlight sharing the same ID")
    func removesAllSpansOfTheSameId() {
        let html = """
        <p><rd-annotation data-annotation-id-value="a">one</rd-annotation></p>
        <p><rd-annotation data-annotation-id-value="a">two</rd-annotation></p>
        """

        let result = AnnotationMarkup.removingAnnotation(id: "a", from: html)

        #expect(result == "<p>one</p>\n<p>two</p>")
    }

    @Test("Leaves highlights with a different ID untouched")
    func leavesOtherIdsUntouched() {
        let html = #"<p><rd-annotation data-annotation-id-value="a">one</rd-annotation></p><p><rd-annotation data-annotation-id-value="b">two</rd-annotation></p>"#

        let result = AnnotationMarkup.removingAnnotation(id: "a", from: html)

        #expect(result == #"<p>one</p><p><rd-annotation data-annotation-id-value="b">two</rd-annotation></p>"#)
    }
}
