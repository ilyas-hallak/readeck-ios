import Foundation

final class KeychainAccountProvider: PCurrentAccountProvider {
    func currentAccount() -> String? {
        let keychain = KeychainHelper.shared
        return Self.account(endpoint: keychain.loadEndpoint(), username: keychain.loadUsername())
    }

    static func account(endpoint: String?, username: String?) -> String? {
        guard let endpoint, !endpoint.isEmpty else { return nil }
        let name = (username ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(name)@\(endpoint)"
    }
}
