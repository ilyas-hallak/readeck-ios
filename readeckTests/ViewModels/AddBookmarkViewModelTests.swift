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

    // MARK: - Clipboard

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
