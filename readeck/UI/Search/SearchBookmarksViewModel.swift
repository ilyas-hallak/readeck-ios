import Foundation
import Combine
import SwiftUI

@MainActor
@Observable
final class SearchBookmarksViewModel {
    private let searchBookmarksUseCase: PSearchBookmarksUseCase

    var searchQuery = "" {
        didSet {
            throttleSearch()
        }
    }
    var bookmarks: BookmarksPage?
    var isLoading = false
    var errorMessage: String?

    private var searchWorkItem: DispatchWorkItem?
    private var textsChange: AnyCancellable?

    init(_ factory: UseCaseFactory = DefaultUseCaseFactory.shared) {
        self.searchBookmarksUseCase = factory.makeSearchBookmarksUseCase()

        // Edited texts go onto the loaded results, a new search would lose the scroll position.
        textsChange = NotificationCenter.default
            .publisher(for: .bookmarkTextsChanged)
            .compactMap { $0.object as? BookmarkTextsChange }
            .sink { [weak self] change in
                Task { @MainActor in
                    self?.bookmarks = self?.bookmarks?.applying(change)
                }
            }
    }

    private func throttleSearch() {
        searchWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            Task {
                await self.search()
            }
        }
        searchWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: workItem)
    }

    func search() async {
        guard !searchQuery.isEmpty else {
            bookmarks = nil
            return
        }
        isLoading = true
        errorMessage = nil
        do {
            let result = try await searchBookmarksUseCase.execute(search: searchQuery)
            bookmarks = result
        } catch {
            errorMessage = "Fehler bei der Suche"
            bookmarks = nil
        }
        isLoading = false
    }
}
