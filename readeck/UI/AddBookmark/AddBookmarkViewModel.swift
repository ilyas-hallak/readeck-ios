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
        didSet {
            links = LinkExtractor.links(in: url)
            // A single line is still being typed or sent as it is.
            unrecognizedLines = trimmedURL.contains(where: \.isNewline) ? LinkExtractor.unrecognizedLines(in: url) : []
        }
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
    private(set) var alertTitle = "Error".localized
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
    /// Lines that look like an address without `https://`. They stay in the form after saving.
    private(set) var unrecognizedLines: [String] = []

    var hasSeveralLinks: Bool { links.count > 1 }

    /// Tells what was found in the text, `nil` as long as it is just one plain URL.
    var recognizedLinksText: String? {
        guard let first = links.first, hasSeveralLinks || first != trimmedURL else { return nil }
        return hasSeveralLinks
            ? String(format: "%lld links recognized, labels apply to all".localized, links.count)
            : "1 link recognized".localized
    }

    var unrecognizedLinesText: String? {
        switch unrecognizedLines.count {
        case 0: nil
        case 1: "1 line not recognized".localized
        default: String(format: "%lld lines not recognized".localized, unrecognizedLines.count)
        }
    }

    var isValid: Bool {
        guard links.isEmpty else { return true }
        return !trimmedURL.isEmpty && !trimmedURL.contains(where: \.isNewline) && URL(string: trimmedURL) != nil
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
            showAlert("Failed to load labels")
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
            try await send(link, title: cleanTitle.isEmpty ? nil : cleanTitle, labels: selectedLabels)
            savedLinks.insert(link)
            finishSaving()
        } catch let error as CreateBookmarkError {
            showAlert(error.localizedDescription)
        } catch {
            showAlert("Error creating bookmark")
        }
    }

    /// Sends one link after the other to go easy on the server. Whatever was not saved
    /// stays in the form, so saving again only sends the rest.
    private func createBookmarks(for links: [String]) async {
        defer {
            saveProgress = nil
            isStopping = false
        }
        // The title field is hidden now, its text would end up on the last remaining link.
        title = ""
        let labels = selectedLabels
        var unsaved: [String] = []
        var isServerUnreachable = false

        for (index, link) in links.enumerated() {
            saveProgress = SaveProgress(current: index + 1, total: links.count)
            var endsRun = false
            do {
                try await send(link, title: nil, labels: labels)
                savedLinks.insert(link)
            } catch {
                Logger.viewModel.error("Failed to save one of several links: \(error)")
                unsaved.append(link)
                isServerUnreachable = Self.isServerUnreachable(error)
                endsRun = isServerUnreachable || Self.statusCode(of: error) == 401
            }
            if endsRun || isStopping {
                unsaved += links[(index + 1)...]
                break
            }
        }

        if unsaved.isEmpty {
            finishSaving()
        } else {
            showUnsaved(unsaved, total: links.count, isServerUnreachable: isServerUnreachable)
        }
    }

    /// Closes the form, unless it had lines that were not recognized.
    private func finishSaving() {
        guard !unrecognizedLines.isEmpty else {
            resetForm()
            hasCreated = true
            return
        }
        title = ""
        url = unrecognizedLines.joined(separator: "\n")
        showAlert(
            "The lines that were not recognized are still in the field. Links start with https://.".localized,
            title: "Saved".localized
        )
    }

    private func showUnsaved(_ unsaved: [String], total: Int, isServerUnreachable: Bool) {
        url = (unsaved + unrecognizedLines).joined(separator: "\n")

        let result = unsaved.count == total
            ? "No link was saved. They are all still in the field.".localized
            : String(
                format: "%lld of %lld links were saved. The others are still in the field.".localized,
                total - unsaved.count,
                total
            )
        if isServerUnreachable {
            showAlert(result, title: "No connection to the server".localized)
        } else {
            showAlert(result, title: isStopping ? "Stopped".localized : "Error".localized)
        }
    }

    /// Every other link would run into the same error.
    private static func isServerUnreachable(_ error: Error) -> Bool {
        error is URLError || [502, 503, 504].contains(statusCode(of: error))
    }

    private static func statusCode(of error: Error) -> Int? {
        switch error as? APIError {
        case .serverError(let code), .serverErrorWithMessage(let code, _): code
        default: nil
        }
    }

    /// Ends saving several links after the current one.
    func stopSaving() {
        isStopping = true
    }

    private func send(_ link: String, title: String?, labels: Set<String>) async throws {
        let request = CreateBookmarkRequest(
            url: link,
            title: title,
            labels: labels.isEmpty ? nil : Array(labels)
        )
        let message = try await createBookmarkUseCase.execute(createRequest: request)
        Logger.viewModel.info("Server response: \(message)")
    }

    private func showAlert(_ message: String, title: String = "Error".localized) {
        alertTitle = title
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
        let offered = found.filter { !savedLinks.contains($0) && !links.contains($0) }

        if offered.isEmpty {
            guard found.isEmpty, URL(string: text) != nil, !trimmedURL.contains(text) else { return }
            clipboardURL = text
        } else {
            let unrecognized = LinkExtractor.unrecognizedLines(in: text).filter { !unrecognizedLines.contains($0) }
            clipboardURL = (offered + unrecognized).joined(separator: "\n")
            clipboardLinkCount = offered.count
        }
        showClipboardButton = true
    }

    func pasteFromClipboard() {
        guard let clipboardURL else { return }
        url = trimmedURL.isEmpty ? clipboardURL : "\(trimmedURL)\n\(clipboardURL)"
        showClipboardButton = false
    }

    func dismissClipboard() {
        showClipboardButton = false
    }

    // MARK: - Form Management

    /// Does nothing while saving, the run still needs what is in the form.
    func clearForm() {
        guard !isLoading else { return }
        resetForm()
    }

    private func resetForm() {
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
