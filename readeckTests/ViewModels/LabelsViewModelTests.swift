import Foundation
import Testing
@testable import readeck

@Suite("LabelsViewModel Tests")
@MainActor
struct LabelsViewModelTests {
    private let old = BookmarkLabel(name: "old", count: 1, href: "old")
    private let new = BookmarkLabel(name: "new", count: 1, href: "new")

    @Test("A new label shows on the first visit")
    func newLabelShowsOnFirstVisit() async {
        let factory = TestUseCaseFactory()
        factory.mockGetLabels.cached = .success([old])
        factory.mockGetLabels.refreshed = .success([old, new])
        let vm = LabelsViewModel(factory: factory)

        await vm.loadLabels()

        #expect(vm.labels.map(\.name) == ["old", "new"])
        #expect(!vm.isLoading)
    }

    @Test("Offline the cached labels stay without an error")
    func cachedLabelsStayWhenRefreshFails() async {
        let factory = TestUseCaseFactory()
        factory.mockGetLabels.cached = .success([old])
        factory.mockGetLabels.refreshed = .failure(URLError(.notConnectedToInternet))
        let vm = LabelsViewModel(factory: factory)

        await vm.loadLabels()

        #expect(vm.labels.map(\.name) == ["old"])
        #expect(vm.errorMessage == nil)
    }
}
