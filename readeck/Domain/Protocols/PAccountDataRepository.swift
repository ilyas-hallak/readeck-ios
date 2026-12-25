import Foundation

protocol PAccountDataRepository: Sendable {
    /// Deletes what the signed-in account left on the device. App settings stay.
    /// Has to run before the credentials are cleared, they tell whose changes to delete.
    /// Without credentials only cached data is deleted.
    func deleteAccountData(includingUnsentChanges: Bool) async throws
}
