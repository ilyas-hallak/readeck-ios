import Foundation
import Testing
@testable import readeck

@Suite("AddBookmarkViewModel Tests")
@MainActor
struct AddBookmarkViewModelTests {
    private let one = "https://a.com/1"
    private let two = "https://b.com/2"
    private let three = "https://c.com/3"

    private func createSUT(clipboard: String? = nil) -> (AddBookmarkViewModel, ConfigurableCreateBookmarkUseCase) {
        let factory = TestUseCaseFactory()
        return (AddBookmarkViewModel(factory, readClipboard: { clipboard }), factory.mockCreateBookmark)
    }

    // MARK: - One link

    @Test("A single link is saved with title and labels")
    func singleLink() async {
        let (vm, useCase) = createSUT()
        vm.url = " \(one)\n"
        vm.title = " My title "
        vm.selectedLabels = ["swift"]

        #expect(vm.recognizedLinksText == nil)
        await vm.createBookmark()

        #expect(useCase.requests.map(\.url) == [one])
        #expect(useCase.requests.first?.title == "My title")
        #expect(useCase.requests.first?.labels == ["swift"])
        #expect(vm.hasCreated)
        #expect(vm.saveProgress == nil)
    }

    @Test("A single link that fails stays in the field")
    func singleLinkFails() async {
        let (vm, useCase) = createSUT()
        useCase.result = .failure(URLError(.notConnectedToInternet))
        vm.url = one

        await vm.createBookmark()

        #expect(vm.url == one)
        #expect(vm.showErrorAlert)
        #expect(!vm.hasCreated)
        #expect(!vm.isLoading)
    }

    @Test("Only the link is sent when it comes with text")
    func linkInText() async {
        let (vm, useCase) = createSUT()
        vm.url = "Look at \(one)!"

        #expect(vm.recognizedLinksText != nil)
        await vm.createBookmark()

        #expect(useCase.requests.map(\.url) == [one])
    }

    // MARK: - Several links

    @Test("Several links are saved in order, with labels and without the title")
    func severalLinks() async {
        let (vm, useCase) = createSUT()
        var progress: [AddBookmarkViewModel.SaveProgress?] = []
        useCase.onExecute = { progress.append(vm.saveProgress) }
        vm.title = "Left over"
        vm.selectedLabels = ["swift"]
        vm.url = "\(one)\n\(two), \(one)"

        await vm.createBookmark()

        #expect(useCase.requests.map(\.url) == [one, two])
        #expect(useCase.requests.allSatisfy { $0.title == nil && $0.labels == ["swift"] })
        #expect(progress == [.init(current: 1, total: 2), .init(current: 2, total: 2)])
        #expect(vm.hasCreated)
        #expect(vm.url.isEmpty)
    }

    @Test("Links that fail stay in the field and only they are sent again")
    func partialFailure() async {
        let (vm, useCase) = createSUT()
        useCase.errorsByURL = [two: APIError.serverError(500)]
        vm.selectedLabels = ["swift"]
        vm.url = [one, two, three].joined(separator: "\n")

        await vm.createBookmark()

        #expect(useCase.requests.map(\.url) == [one, two, three])
        #expect(vm.url == two)
        #expect(vm.showErrorAlert)
        #expect(vm.errorMessage?.contains("2") == true)
        #expect(vm.errorMessage?.contains("3") == true)
        #expect(vm.selectedLabels == ["swift"])
        #expect(!vm.hasCreated)
        #expect(!vm.isLoading)

        useCase.errorsByURL = [:]
        await vm.createBookmark()

        #expect(useCase.requests.map(\.url) == [one, two, three, two])
        #expect(vm.hasCreated)
    }

    @Test("A lost connection ends the run and keeps the rest")
    func connectionLost() async {
        let (vm, useCase) = createSUT()
        useCase.errorsByURL = [two: URLError(.notConnectedToInternet)]
        vm.url = [one, two, three].joined(separator: "\n")

        await vm.createBookmark()

        #expect(useCase.requests.map(\.url) == [one, two])
        #expect(vm.url == "\(two)\n\(three)")
        #expect(!vm.hasCreated)
    }

    @Test("Stopping keeps the links that were not sent yet")
    func stop() async {
        let (vm, useCase) = createSUT()
        useCase.onExecute = { vm.stopSaving() }
        vm.url = [one, two, three].joined(separator: "\n")

        await vm.createBookmark()

        #expect(useCase.requests.map(\.url) == [one])
        #expect(vm.url == "\(two)\n\(three)")
        #expect(!vm.isStopping)
    }

    @Test("Text after a single link is sent unchanged")
    func singleLinkUnchanged() async {
        let (vm, useCase) = createSUT()
        vm.url = "https://a.com/foo bar"

        #expect(vm.recognizedLinksText == nil)
        await vm.createBookmark()

        #expect(useCase.requests.map(\.url) == ["https://a.com/foo bar"])
        #expect(vm.hasCreated)
    }

    // MARK: - Lines without https

    @Test("A line without https is announced and stays in the field", arguments: [
        ["https://a.com/1", "example.com/2", "https://b.com/3"],
        ["https://a.com/1", "example.com/2"]
    ])
    func unrecognizedLine(lines: [String]) async {
        let (vm, useCase) = createSUT()
        vm.url = lines.joined(separator: "\n")

        #expect(vm.unrecognizedLinesText != nil)
        await vm.createBookmark()

        #expect(useCase.requests.map(\.url) == lines.filter { $0 != "example.com/2" })
        #expect(vm.url == "example.com/2")
        #expect(vm.showErrorAlert)
        #expect(!vm.hasCreated)
    }

    @Test("Failed links and lines without https stay together")
    func unrecognizedLineAfterFailure() async {
        let (vm, useCase) = createSUT()
        useCase.errorsByURL = [two: APIError.serverError(500)]
        vm.url = [one, "example.com/2", two].joined(separator: "\n")

        await vm.createBookmark()

        #expect(vm.url == "\(two)\nexample.com/2")
    }

    @Test("Several lines without any link cannot be saved")
    func onlyUnrecognizedLines() {
        let (vm, _) = createSUT()
        vm.url = "example.com"
        #expect(vm.isValid)
        #expect(vm.unrecognizedLinesText == nil)

        vm.url = "example.com\nexample.org"
        #expect(!vm.isValid)
        #expect(vm.unrecognizedLines.count == 2)
    }

    // MARK: - Ending a run early

    @Test("Errors that hit every link end the run", arguments: [401, 502, 503, 504])
    func endsRun(statusCode: Int) async {
        let (vm, useCase) = createSUT()
        useCase.result = .failure(APIError.serverErrorWithMessage(statusCode: statusCode, message: "No"))
        vm.url = [one, two, three].joined(separator: "\n")

        await vm.createBookmark()

        #expect(useCase.requests.map(\.url) == [one])
        #expect(vm.links == [one, two, three])
        #expect(vm.showErrorAlert)
    }

    @Test("The hidden title does not end up on the last remaining link")
    func titleIsDropped() async {
        let (vm, useCase) = createSUT()
        useCase.errorsByURL = [two: APIError.serverError(500)]
        vm.title = "Title of the first link"
        vm.url = "\(one)\n\(two)"
        await vm.createBookmark()

        useCase.errorsByURL = [:]
        await vm.createBookmark()

        #expect(useCase.requests.last?.url == two)
        #expect(useCase.requests.last?.title == nil)
    }

    @Test("Changes during a run do not affect it")
    func labelsAreFixed() async {
        let (vm, useCase) = createSUT()
        vm.selectedLabels = ["swift"]
        vm.url = "\(one)\n\(two)"
        useCase.onExecute = {
            vm.selectedLabels = ["other"]
            vm.clearForm()
            #expect(!vm.url.isEmpty)
        }

        await vm.createBookmark()

        #expect(useCase.requests.map(\.labels) == [["swift"], ["swift"]])
    }

    // MARK: - Clipboard

    @Test("Pasting adds to the links in the field")
    func pasteAppends() {
        let (vm, _) = createSUT(clipboard: "\(two)\nexample.com/2\n\(three)")
        vm.url = one
        vm.checkClipboard()
        vm.pasteFromClipboard()

        #expect(vm.links == [one, two, three])
        #expect(vm.unrecognizedLines == ["example.com/2"])

        vm.checkClipboard()
        #expect(!vm.showClipboardButton)
    }

    @Test("Several links in the clipboard are offered together")
    func clipboardWithSeveralLinks() {
        let (vm, _) = createSUT(clipboard: "First \(one), then \(two)")

        vm.checkClipboard()
        #expect(vm.showClipboardButton)
        #expect(vm.clipboardLinkCount == 2)

        vm.pasteFromClipboard()
        vm.checkClipboard()
        #expect(vm.links == [one, two])
        #expect(!vm.showClipboardButton)
    }

    @Test("Links that were already saved are not offered again")
    func clipboardAfterPartialFailure() async {
        let (vm, useCase) = createSUT(clipboard: "\(one)\n\(two)\n\(three)")
        useCase.errorsByURL = [two: APIError.serverError(500), three: APIError.serverError(500)]
        vm.checkClipboard()
        vm.pasteFromClipboard()

        await vm.createBookmark()
        vm.checkClipboard()
        #expect(!vm.showClipboardButton)

        vm.url = ""
        vm.checkClipboard()
        #expect(vm.clipboardURL == "\(two)\n\(three)")
    }

    @Test("An empty clipboard offers nothing")
    func emptyClipboard() {
        let (vm, _) = createSUT()
        vm.checkClipboard()
        #expect(!vm.showClipboardButton)
    }
}
