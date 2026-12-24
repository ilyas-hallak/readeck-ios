import Foundation

protocol PCurrentAccountProvider: Sendable {
    /// Identifies the signed-in user on their server, nil while signed out.
    func currentAccount() -> String?
}
