import Foundation
import Observation

@MainActor
@Observable
final class LabelsViewModel {
    private let getLabelsUseCase: PGetLabelsUseCase

    var labels: [BookmarkLabel] = []
    var isLoading: Bool
    var errorMessage: String?

    init(factory: UseCaseFactory = DefaultUseCaseFactory.shared, labels: [BookmarkLabel] = [], isLoading: Bool = false, errorMessage: String? = nil) {
        self.labels = labels
        self.isLoading = isLoading
        self.errorMessage = errorMessage
        getLabelsUseCase = factory.makeGetLabelsUseCase()
    }

    func loadLabels() async {
        // Only the first load shows the spinner, later ones keep the list and its position.
        isLoading = labels.isEmpty
        errorMessage = nil
        do {
            labels = try await getLabelsUseCase.execute()
        } catch {
            errorMessage = "Error loading labels"
        }
        isLoading = false

        await refreshFromServer()
    }

    private func refreshFromServer() async {
        do {
            labels = try await getLabelsUseCase.refresh()
            errorMessage = nil
        } catch {
            // The cached labels stay on screen, e.g. while offline.
            Logger.viewModel.warning("Could not refresh labels: \(error.localizedDescription)")
        }
    }
}
