import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class SettingsServerViewModel {
    // MARK: - Use Cases

    private let loginUseCase: PLoginUseCase
    private let logoutUseCase: PLogoutUseCase
    private let offlineCacheSyncUseCase: POfflineCacheSyncUseCase
    private let syncPendingBookmarkChangesUseCase: PSyncPendingBookmarkChangesUseCase
    private let offlineBookmarkSyncUseCase: POfflineBookmarkSyncUseCase
    private let checkServerReachabilityUseCase: PCheckServerReachabilityUseCase
    private let saveServerSettingsUseCase: PSaveServerSettingsUseCase
    private let loadSettingsUseCase: PLoadSettingsUseCase
    private let detectLoginMethodUseCase: PDetectLoginMethodUseCase
    private let loginWithOAuthUseCase: PLoginWithOAuthUseCase
    private let authRepository: PAuthRepository
    private let settingsRepository: PSettingsRepository

    // MARK: - Server Settings
    var endpoint = ""
    var username = ""
    var password = ""
    var isLoading = false
    var isLoggedIn = false

    // MARK: - Logout
    enum LogoutStep {
        case sendingChanges
        case loggingOut
    }

    private(set) var logoutStep: LogoutStep?
    private(set) var unsentChangesCount = 0
    var isConfirmingLogout = false

    // MARK: - OAuth Support
    /// Set when the password login hit a server that has no password login.
    var serverRequiresOAuth = false

    var customHeaders: [String: String] = [:]
    var showingHeadersSection = false

    var editingHeaderKey: String?
    var editingHeaderKeyValue = ""
    var editingHeaderValue = ""

    // MARK: - Messages
    var errorMessage: String?
    var successMessage: String?

    private var hasFinishedSetup: Bool {
        settingsRepository.hasFinishedSetup
    }

    init(_ factory: UseCaseFactory = DefaultUseCaseFactory.shared) {
        self.loginUseCase = factory.makeLoginUseCase()
        self.logoutUseCase = factory.makeLogoutUseCase()
        self.offlineCacheSyncUseCase = factory.makeOfflineCacheSyncUseCase()
        self.syncPendingBookmarkChangesUseCase = factory.makeSyncPendingBookmarkChangesUseCase()
        self.offlineBookmarkSyncUseCase = factory.makeOfflineBookmarkSyncUseCase()
        self.checkServerReachabilityUseCase = factory.makeCheckServerReachabilityUseCase()
        self.saveServerSettingsUseCase = factory.makeSaveServerSettingsUseCase()
        self.loadSettingsUseCase = factory.makeLoadSettingsUseCase()
        self.detectLoginMethodUseCase = factory.makeDetectLoginMethodUseCase()
        self.loginWithOAuthUseCase = factory.makeLoginWithOAuthUseCase()
        self.authRepository = factory.makeAuthRepository()
        self.settingsRepository = factory.makeSettingsRepository()
    }

    var isSetupMode: Bool {
        !hasFinishedSetup
    }

    func loadServerSettings() async {
        do {
            if let settings = try await loadSettingsUseCase.execute() {
                endpoint = settings.endpoint ?? ""
                username = settings.username ?? ""
                password = settings.password ?? ""
                isLoggedIn = settings.isLoggedIn
            }
            // Load custom headers from Keychain
            if let headers = KeychainHelper.shared.loadCustomHeaders() {
                customHeaders = headers
            } else {
                customHeaders = [:]
            }
        } catch {
            errorMessage = "Error loading settings"
        }
    }

    func saveServerSettings() async {
        guard canLogin else {
            errorMessage = "Please fill in all fields."
            return
        }
        clearMessages()
        serverRequiresOAuth = false
        isLoading = true
        defer { isLoading = false }
        do {
            // Normalize endpoint before saving
            let normalizedEndpoint = EndpointValidator.normalize(endpoint)

            // Save custom headers to Keychain BEFORE login so they're available during login
            _ = KeychainHelper.shared.saveCustomHeaders(customHeaders)

            let user = try await loginUseCase.execute(endpoint: normalizedEndpoint, username: username.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
            try await saveServerSettingsUseCase.execute(endpoint: normalizedEndpoint, username: username, password: password, token: user.token)

            // Update local endpoint with normalized version
            endpoint = normalizedEndpoint

            isLoggedIn = true
            successMessage = "Server settings saved and successfully logged in."
            try await settingsRepository.saveHasFinishedSetup(true)
            NotificationCenter.default.post(name: .setupStatusChanged, object: nil)
        } catch APIError.endpointNotAvailable {
            serverRequiresOAuth = true
            isLoggedIn = false
        } catch {
            errorMessage = "Connection or login failed: \(error.localizedDescription)"
            isLoggedIn = false
        }
    }

    /// Sends what is still waiting, so the confirmation only warns about what would really be lost.
    func prepareLogout() async {
        guard logoutStep == nil else { return }
        logoutStep = .sendingChanges
        defer { logoutStep = nil }

        unsentChangesCount = await countUnsentChanges()
        if unsentChangesCount > 0, await checkServerReachabilityUseCase.execute() {
            await syncPendingBookmarkChangesUseCase.sync()
            await offlineBookmarkSyncUseCase.syncOfflineBookmarks()
            unsentChangesCount = await countUnsentChanges()
        }
        // Sending may have found the session expired, then the user is signed out already.
        isConfirmingLogout = hasFinishedSetup
    }

    private func countUnsentChanges() async -> Int {
        await syncPendingBookmarkChangesUseCase.pendingCount() + offlineBookmarkSyncUseCase.getOfflineBookmarksCount()
    }

    func logout() async {
        guard logoutStep == nil, hasFinishedSetup else { return }
        logoutStep = .loggingOut
        defer { logoutStep = nil }

        // More can be waiting by now, for example from the share extension.
        let currentCount = await countUnsentChanges()
        guard currentCount <= unsentChangesCount else {
            unsentChangesCount = currentCount
            isConfirmingLogout = true
            return
        }

        do {
            try await offlineCacheSyncUseCase.withSyncStopped {
                try await logoutUseCase.execute(discardingUnsentChanges: true)
            }
            isLoggedIn = false
            successMessage = "Logged out"
            NotificationCenter.default.post(name: .setupStatusChanged, object: nil)
        } catch {
            errorMessage = "Error logging out".localized
        }
    }

    func clearMessages() {
        errorMessage = nil
        successMessage = nil
    }

    var canLogin: Bool {
        !username.isEmpty && !password.isEmpty
    }

    // MARK: - OAuth Methods

    /// Returns nil and shows an error when the server could not be asked.
    func checkLoginMethod() async -> LoginMethod? {
        guard !endpoint.isEmpty else { return nil }

        clearMessages()
        isLoading = true
        defer { isLoading = false }

        // Proxies that need custom headers would reject the server check without them
        _ = KeychainHelper.shared.saveCustomHeaders(customHeaders)

        do {
            return try await detectLoginMethodUseCase.execute(endpoint: EndpointValidator.normalize(endpoint))
        } catch {
            errorMessage = String(localized: "Could not reach the server: \(error.localizedDescription)")
            return nil
        }
    }

    func loginWithOAuth() async {
        guard !endpoint.isEmpty else {
            errorMessage = "Please enter a server endpoint."
            return
        }

        clearMessages()
        isLoading = true
        defer { isLoading = false }

        do {
            let normalizedEndpoint = EndpointValidator.normalize(endpoint)

            // Save custom headers to Keychain BEFORE OAuth login so they're available during the OAuth flow
            _ = KeychainHelper.shared.saveCustomHeaders(customHeaders)

            let (token, clientId) = try await loginWithOAuthUseCase.execute(endpoint: normalizedEndpoint)

            // Save OAuth token, client ID and mark as logged in
            try await authRepository.loginWithOAuth(endpoint: normalizedEndpoint, token: token, clientId: clientId)

            // Update local endpoint with normalized version
            endpoint = normalizedEndpoint

            isLoggedIn = true
            successMessage = "Successfully logged in with OAuth."
            try await settingsRepository.saveHasFinishedSetup(true)
            NotificationCenter.default.post(name: .setupStatusChanged, object: nil)
        } catch {
            errorMessage = "OAuth login failed: \(error.localizedDescription)"
            isLoggedIn = false
        }
    }

    func addHeader(key: String, value: String) {
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty && HTTPHeadersHelper.isHeaderNameAllowed(trimmedKey) else {
            return
        }
        var newHeaders = customHeaders
        newHeaders[trimmedKey] = value
        customHeaders = newHeaders
    }

    func removeHeader(key: String) {
        var newHeaders = customHeaders
        newHeaders.removeValue(forKey: key)
        customHeaders = newHeaders
    }

    func updateHeader(key: String, value: String) {
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty && HTTPHeadersHelper.isHeaderNameAllowed(trimmedKey) else {
            return
        }
        var newHeaders = customHeaders
        newHeaders[trimmedKey] = value
        customHeaders = newHeaders
    }

    // MARK: - Header Editing Methods

    func startEditingHeader(key: String) {
        editingHeaderKey = key
        editingHeaderKeyValue = key
        editingHeaderValue = customHeaders[key] ?? ""
    }

    func cancelEditingHeader() {
        editingHeaderKey = nil
        editingHeaderKeyValue = ""
        editingHeaderValue = ""
    }

    func finishEditingHeader(originalKey: String, newKey: String, newValue: String) {
        if newKey != originalKey {
            removeHeader(key: originalKey)
            addHeader(key: newKey, value: newValue)
        } else {
            updateHeader(key: originalKey, value: newValue)
        }
        cancelEditingHeader()
    }
}
