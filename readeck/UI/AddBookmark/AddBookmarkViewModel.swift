import Foundation
import UIKit

@MainActor
@Observable
final class AddBookmarkViewModel {
    // MARK: - Dependencies

    private let createBookmarkUseCase: PCreateBookmarkUseCase
    private let getLabelsUseCase: PGetLabelsUseCase
    private let createLabelUseCase: PCreateLabelUseCase
    private let syncTagsUseCase: PSyncTagsUseCase
    private let readClipboard: () -> String?

    init(
        _ factory: UseCaseFactory = DefaultUseCaseFactory.shared,
        // Some apps copy several links as separate items instead of one text.
        readClipboard: @escaping () -> String? = { UIPasteboard.general.strings?.joined(separator: "\n") }
    ) {
        self.readClipboard = readClipboard
        self.createBookmarkUseCase = factory.makeCreateBookmarkUseCase()
        self.getLabelsUseCase = factory.makeGetLabelsUseCase()
        self.createLabelUseCase = factory.makeCreateLabelUseCase()
        self.syncTagsUseCase = factory.makeSyncTagsUseCase()
    }

    // MARK: - Form Data
    var url = "" {
        didSet { links = LinkExtractor.links(in: url) }
    }
    var title = ""
    var labelsText = ""

    // MARK: - Labels/Tags Management

    var allLabels: [BookmarkLabel] = []
    var selectedLabels: Set<String> = []
    var searchText = ""
    var isLabelsLoading = false

    // MARK: - UI State

    var isLoading = false
    var errorMessage: String?
    var showErrorAlert = false
    var hasCreated = false
    private(set) var saveProgress: SaveProgress?
    private(set) var isStopping = false
    /// Links saved since the form was opened, so the clipboard does not offer them again.
    private var savedLinks: Set<String> = []

    struct SaveProgress: Equatable {
        let current: Int
        let total: Int
    }

    // MARK: - Clipboard Management

    var clipboardURL: String?
    private(set) var clipboardLinkCount = 0
    var showClipboardButton = false

    // MARK: - Computed Properties

    private var trimmedURL: String {
        url.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Stored instead of computed, the form reads it several times per redraw.
    private(set) var links: [String] = []

    var hasSeveralLinks: Bool { links.count > 1 }

    /// Tells what was found in the text, `nil` as long as it is just one plain URL.
    var recognizedLinksText: String? {
        guard let first = links.first, hasSeveralLinks || first != trimmedURL else { return nil }
        return hasSeveralLinks
            ? String(format: "%lld links recognized".localized, links.count)
            : "1 link recognized".localized
    }

    var isValid: Bool {
        !links.isEmpty || (!trimmedURL.isEmpty && URL(string: trimmedURL) != nil)
    }

    var parsedLabels: [String] {
        labelsText
            .components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var availableLabels: [BookmarkLabel] {
        allLabels.filter { !selectedLabels.contains($0.name) }
    }

    var filteredLabels: [BookmarkLabel] {
        if searchText.isEmpty {
            return availableLabels
        }
        return availableLabels.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }

    // MARK: - Labels Management

    /// Triggers background sync of tags from server to Core Data
    /// CoreDataTagManagementView will automatically update via @FetchRequest
    func syncTags() async {
        try? await syncTagsUseCase.execute()
    }

    func loadAllLabels() async {
        isLabelsLoading = true
        defer { isLabelsLoading = false }

        do {
            let labels = try await getLabelsUseCase.execute()
            allLabels = labels.sorted { $0.count > $1.count }
        } catch {
            errorMessage = "Failed to load labels"
            showErrorAlert = true
        }
    }

    func addCustomTag() {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let lowercased = trimmed.lowercased()
        let allExisting = Set(allLabels.map { $0.name.lowercased() })
        let allSelected = Set(selectedLabels.map { $0.lowercased() })

        if allExisting.contains(lowercased) || allSelected.contains(lowercased) {
            // Tag already exists, don't add
            return
        }
        selectedLabels.insert(trimmed)
        searchText = ""

        // Save new label to Core Data so it's available next time
        Task {
            try? await createLabelUseCase.execute(name: trimmed)
        }
    }

    func toggleLabel(_ label: String) {
        if selectedLabels.contains(label) {
            selectedLabels.remove(label)
        } else {
            selectedLabels.insert(label)
        }
        searchText = ""
    }

    func removeLabel(_ label: String) {
        selectedLabels.remove(label)
    }

    // MARK: - Bookmark Creation

    func createBookmark() async {
        guard isValid, !isLoading else { return }

        isLoading = true
        errorMessage = nil
        hasCreated = false

        if hasSeveralLinks {
            await createBookmarks(for: links)
        } else {
            await createSingleBookmark(for: links.first ?? trimmedURL)
        }

        isLoading = false
    }

    private func createSingleBookmark(for link: String) async {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await send(link, title: cleanTitle.isEmpty ? nil : cleanTitle)
            clearForm()
            hasCreated = true
        } catch let error as CreateBookmarkError {
            showError(error.localizedDescription)
        } catch {
            showError("Error creating bookmark")
        }
    }

    /// Sends one link after the other to go easy on the server. Whatever was not saved
    /// stays in the form, so saving again only sends the rest.
    private func createBookmarks(for links: [String]) async {
        defer {
            saveProgress = nil
            isStopping = false
        }
        var unsaved: [String] = []

        for (index, link) in links.enumerated() {
            saveProgress = SaveProgress(current: index + 1, total: links.count)
            do {
                try await send(link, title: nil)
                savedLinks.insert(link)
            } catch {
                Logger.viewModel.error("Failed to save one of several links: \(error)")
                unsaved.append(link)
                // Without a connection every other link would run into the same timeout.
                if error is URLError { isStopping = true }
            }
            if isStopping {
                unsaved += links[(index + 1)...]
                break
            }
        }

        if unsaved.isEmpty {
            clearForm()
            hasCreated = true
        } else {
            url = unsaved.joined(separator: "\n")
            showError(String(
                format: "%lld of %lld links were saved. The others are still in the field.".localized,
                links.count - unsaved.count,
                links.count
            ))
        }
    }

    /// Ends saving several links after the current one.
    func stopSaving() {
        isStopping = true
    }

    private func send(_ link: String, title: String?) async throws {
        let request = CreateBookmarkRequest(
            url: link,
            title: title,
            labels: selectedLabels.isEmpty ? nil : Array(selectedLabels)
        )
        let message = try await createBookmarkUseCase.execute(createRequest: request)
        Logger.viewModel.info("Server response: \(message)")
    }

    private func showError(_ message: String) {
        errorMessage = message
        showErrorAlert = true
    }

    // MARK: - Clipboard Management

    func checkClipboard() {
        clipboardURL = nil
        clipboardLinkCount = 0
        showClipboardButton = false

        guard let text = readClipboard() else { return }
        let found = LinkExtractor.links(in: text)
        let offered = found.filter { !savedLinks.contains($0) }

        if offered.isEmpty {
            guard found.isEmpty, URL(string: text) != nil, text != trimmedURL else { return }
            clipboardURL = text
        } else {
            guard offered != links else { return }
            clipboardURL = offered.joined(separator: "\n")
            clipboardLinkCount = offered.count
        }
        showClipboardButton = true
    }

    func pasteFromClipboard() {
        guard let clipboardURL else { return }
        url = clipboardURL
        showClipboardButton = false
    }

    func dismissClipboard() {
        showClipboardButton = false
    }

    // MARK: - Form Management

    func clearForm() {
        url = ""
        title = ""
        labelsText = ""
        selectedLabels.removeAll()
        searchText = ""
        clipboardURL = nil
        clipboardLinkCount = 0
        showClipboardButton = false
        savedLinks.removeAll()
    }
}
