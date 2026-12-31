import Testing
import Foundation
@testable import readeck

@Suite("HighlightEditorViewModel Tests")
@MainActor
final class HighlightEditorViewModelTests {
    private let factory = TestUseCaseFactory()
    /// Every state the article behind the editor was told to show.
    private var shown: [Annotation] = []

    private func makeEditor(color: String = "yellow", note: String = "", version: String = "0.23.6") async -> HighlightEditorViewModel {
        factory.mockGetServerInfo.result = .success(ServerInfo(version: version, isReachable: true, features: []))
        let editor = HighlightEditorViewModel(
            annotation: .stub(color: color, note: note), bookmarkId: "42", factory: factory
        ) { [weak self] in self?.shown.append($0) }
        await editor.loadCapabilities()
        return editor
    }

    // MARK: - Color

    @Test("The new color is shown before the server answers")
    func colorIsOptimistic() async {
        let editor = await makeEditor()
        var colorWhileSaving: String?
        factory.mockUpdateAnnotation.whileSaving = { colorWhileSaving = self.shown.last?.color }

        await editor.selectColor(.blue)

        #expect(colorWhileSaving == "blue")
        #expect(editor.color == "blue")
        #expect(shown.last?.color == "blue")
    }

    @Test("A color that could not be saved is taken back", arguments: ["yellow", "none"])
    func colorRollsBack(original: String) async {
        let editor = await makeEditor(color: original)
        factory.mockUpdateAnnotation.result = .failure(TestError.networkError)

        await editor.selectColor(.blue)

        #expect(shown.map(\.color) == ["blue", original])
        #expect(editor.color == original)
        #expect(editor.errorMessage != nil)
    }

    @Test("An error after closing goes to the screen behind the editor")
    func lateError() async {
        let editor = await makeEditor()
        var lateError: String?
        factory.mockUpdateAnnotation.whileSaving = { editor.editorDidClose { lateError = $0 } }
        factory.mockUpdateAnnotation.result = .failure(TestError.networkError)

        await editor.selectColor(.blue)

        #expect(lateError != nil)
        #expect(editor.errorMessage == nil)
        #expect(shown.last?.color == "yellow")
    }

    @Test("An error while the editor slides away is not lost")
    func errorWhileClosing() async {
        let editor = await makeEditor()
        factory.mockUpdateAnnotation.whileSaving = { editor.editorWillClose() }
        factory.mockUpdateAnnotation.result = .failure(
            AnnotationUpdateError.changedOnServer(.stub(color: "red"))
        )

        await editor.selectColor(.blue)
        var lateError: String?
        editor.editorDidClose { lateError = $0 }

        #expect(lateError != nil)
        #expect(editor.conflict == nil)
        #expect(shown.last?.color == "red")
    }

    @Test("Changing the color keeps an unsaved note and still notices a note changed elsewhere")
    func colorKeepsDraft() async {
        let editor = await makeEditor(note: "old")
        editor.noteDraft = "mine"
        factory.mockUpdateAnnotation.result = .success(.stub(color: "blue", note: "web"))

        await editor.selectColor(.blue)
        _ = await editor.saveNote()

        #expect(factory.mockUpdateAnnotation.calls.last?.annotation.note == "old")
        #expect(factory.mockUpdateAnnotation.calls.last?.change == .note("mine"))
    }

    // MARK: - Note

    @Test("A failed save keeps the typed note")
    func failedNoteKeepsDraft() async {
        let editor = await makeEditor(note: "old")
        editor.noteDraft = "mine"
        factory.mockUpdateAnnotation.result = .failure(AnnotationUpdateError.noteNotSaved)

        #expect(await editor.saveNote() == false)

        #expect(editor.noteDraft == "mine")
        #expect(editor.hasUnsavedNote)
        #expect(editor.errorMessage != nil)
    }

    @Test("The limit counts code points after trimming, like the server", arguments: [
        (String(repeating: "ä", count: 1024), 1024, true),
        (String(repeating: "😀", count: 1024) + " \n", 1024, true),
        (String(repeating: "😀", count: 1025), 1025, false),
        (String(repeating: "👨‍👩‍👧", count: 204), 1020, true),
        (String(repeating: "👨‍👩‍👧", count: 205), 1025, false),
        (String(repeating: "e\u{301}", count: 513), 1026, false)
    ])
    func noteLimit(note: String, length: Int, isAllowed: Bool) async {
        let editor = await makeEditor()
        editor.noteDraft = note

        #expect(editor.noteLength == length)
        #expect(editor.canSaveNote == isAllowed)
    }

    @Test("Whitespace alone is no change")
    func whitespaceIsNoChange() async {
        let editor = await makeEditor(note: "old")
        editor.noteDraft = " old\n"

        #expect(!editor.hasUnsavedNote)
        #expect(!editor.canSaveNote)
    }

    @Test("Notes are only offered from 0.22 on", arguments: [("0.21.6", false), ("0.22.0", true)])
    func noteNeedsServerSupport(version: String, isOffered: Bool) async {
        let editor = await makeEditor(version: version)

        #expect(editor.showsNote == isOffered)
        #expect(editor.canEditNote == isOffered)
    }

    @Test("Without server info an existing note can be read but not edited")
    func noteWithoutServerInfo() async {
        factory.mockGetServerInfo.result = .failure(TestError.networkError)
        let editor = HighlightEditorViewModel(
            annotation: .stub(color: "red", note: "old"), bookmarkId: "42", factory: factory
        ) { _ in }
        await editor.loadCapabilities()

        #expect(editor.showsNote)
        #expect(!editor.canEditNote)
    }

    @Test("The note stays editable when the server goes away while typing")
    func noteSurvivesConnectionLoss() async {
        let editor = await makeEditor()
        editor.noteDraft = "mine"
        factory.mockGetServerInfo.result = .failure(TestError.networkError)

        await editor.loadCapabilities()

        #expect(editor.canEditNote)
        #expect(editor.noteDraft == "mine")
    }

    // MARK: - Offline copy

    @Test("Only what the server has goes into the offline copy")
    func updatesOfflineCopy() async {
        let editor = await makeEditor()
        factory.mockUpdateAnnotation.result = .failure(TestError.networkError)
        await editor.selectColor(.blue)
        #expect(factory.mockUpdateCachedHighlights.styles.isEmpty)

        factory.mockUpdateAnnotation.result = nil
        await editor.selectColor(.red)

        #expect(factory.mockUpdateCachedHighlights.styles == [HighlightStyle(.stub(color: "red"))])
    }

    // MARK: - Removal

    @Test("Removing warns about a note, even one just written on the web", arguments: [
        ("old", "", true), ("", "web", true), ("", "", false)
    ])
    func removalLosesNote(local: String, onServer: String, isLost: Bool) async {
        let editor = await makeEditor(note: local)
        factory.mockGetAnnotations.result = .success([.stub(note: onServer)])

        #expect(await editor.removalLosesNote() == isLost)
    }

    // MARK: - Conflicts

    private func makeConflict() async throws -> (HighlightEditorViewModel, HighlightEditorViewModel.Conflict) {
        let editor = await makeEditor(note: "old")
        editor.noteDraft = "mine"
        factory.mockUpdateAnnotation.result = .failure(
            AnnotationUpdateError.changedOnServer(.stub(color: "red", note: "web"))
        )
        #expect(await editor.saveNote() == false)
        #expect(editor.noteDraft == "mine")
        factory.mockUpdateAnnotation.result = nil
        return (editor, try #require(editor.conflict))
    }

    @Test("Keeping the own version saves it on top of the server's")
    func keepsOwnVersion() async throws {
        let (editor, conflict) = try await makeConflict()

        #expect(await editor.keepOwnVersion(of: conflict))

        #expect(factory.mockUpdateAnnotation.calls.last?.annotation.note == "web")
        #expect(factory.mockUpdateAnnotation.calls.last?.change == .note("mine"))
        #expect(shown.last?.note == "mine")
    }

    @Test("Using the server version replaces the draft without a request")
    func usesServerVersion() async throws {
        let (editor, conflict) = try await makeConflict()
        let callCount = factory.mockUpdateAnnotation.calls.count

        await editor.useServerVersion(of: conflict)

        #expect(editor.noteDraft == "web")
        #expect(editor.color == "red")
        #expect(!editor.hasUnsavedNote)
        #expect(shown.last?.note == "web")
        #expect(factory.mockUpdateAnnotation.calls.count == callCount)
    }
}
