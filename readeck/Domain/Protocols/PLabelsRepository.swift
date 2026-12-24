import Foundation

protocol PLabelsRepository: Sendable {
    /// The cached labels. Refreshes the cache in the background.
    func getLabels() async throws -> [BookmarkLabel]
    /// Waits for the server, so labels added a moment ago are included.
    func refreshLabels() async throws -> [BookmarkLabel]
    func saveLabels(_ dtos: [BookmarkLabelDto]) async throws
    func saveNewLabel(name: String) async throws
}
