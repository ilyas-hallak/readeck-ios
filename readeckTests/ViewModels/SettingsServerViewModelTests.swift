import Foundation
import Testing
@testable import readeck

@Suite("SettingsServerViewModel login method", .serialized)
@MainActor
final class SettingsServerViewModelTests {
    private let factory = TestUseCaseFactory()
    // The view model writes custom headers to the real keychain, so put the old value back
    private let savedHeaders = KeychainHelper.shared.loadCustomHeaders()

    deinit {
        KeychainHelper.shared.saveCustomHeaders(savedHeaders ?? [:])
    }

    @Test("failed server check shows an error and no login method")
    func failedServerCheck() async {
        factory.mockDetectLoginMethod.result = .failure(URLError(.timedOut))
        let viewModel = makeViewModel()

        let method = await viewModel.checkLoginMethod()

        #expect(method == nil)
        #expect(viewModel.errorMessage != nil)
        #expect(viewModel.isLoading == false)
    }

    @Test("successful server check returns the method without an error")
    func successfulServerCheck() async {
        factory.mockDetectLoginMethod.result = .success(.oauth)
        let viewModel = makeViewModel()

        let method = await viewModel.checkLoginMethod()

        #expect(method == .oauth)
        #expect(viewModel.errorMessage == nil)
    }

    @Test("password login on a server without /api/auth asks for OAuth instead of failing")
    func passwordLoginEndpointMissing() async {
        factory.mockLogin.result = .failure(APIError.endpointNotAvailable)
        let viewModel = makeViewModel()
        viewModel.username = "user"
        viewModel.password = "secret"

        await viewModel.saveServerSettings()

        #expect(viewModel.serverRequiresOAuth)
        #expect(viewModel.errorMessage == nil)
        #expect(viewModel.isLoggedIn == false)
    }

    @Test("other password login errors are shown")
    func passwordLoginFails() async {
        factory.mockLogin.result = .failure(APIError.serverError(401))
        let viewModel = makeViewModel()
        viewModel.username = "user"
        viewModel.password = "wrong"

        await viewModel.saveServerSettings()

        #expect(viewModel.serverRequiresOAuth == false)
        #expect(viewModel.errorMessage != nil)
    }

    @Test("a new password login attempt clears the OAuth hint of the last one")
    func retryClearsOAuthHint() async {
        factory.mockLogin.result = .failure(APIError.serverError(401))
        let viewModel = makeViewModel()
        viewModel.serverRequiresOAuth = true
        viewModel.username = "user"
        viewModel.password = "wrong"

        await viewModel.saveServerSettings()

        #expect(viewModel.serverRequiresOAuth == false)
    }

    // MARK: - Logout

    @Test("changes that can still be sent are sent before the logout is confirmed")
    func prepareLogoutSendsChanges() async {
        factory.mockSyncPendingBookmarkChanges.pendingCountValue = 0
        factory.mockOfflineBookmarkSync.count = 2
        factory.mockOfflineBookmarkSync.countAfterSync = 0
        factory.mockCheckReachability.isReachable = true
        let viewModel = makeViewModel()

        await viewModel.prepareLogout()

        #expect(factory.mockSyncPendingBookmarkChanges.syncCallCount == 1)
        #expect(factory.mockOfflineBookmarkSync.syncCount == 1)
        #expect(viewModel.unsentChangesCount == 0)
        #expect(viewModel.isConfirmingLogout)
        #expect(factory.mockLogout.executeCalled == false)
    }

    @Test("the logout warns about unsent changes when the server is unreachable")
    func prepareLogoutWarnsWhenUnreachable() async {
        factory.mockSyncPendingBookmarkChanges.pendingCountValue = 1
        factory.mockOfflineBookmarkSync.count = 2
        factory.mockCheckReachability.isReachable = false
        let viewModel = makeViewModel()

        await viewModel.prepareLogout()

        #expect(factory.mockSyncPendingBookmarkChanges.syncCallCount == 0)
        #expect(factory.mockOfflineBookmarkSync.syncCount == 0)
        #expect(viewModel.unsentChangesCount == 3)
        #expect(viewModel.isConfirmingLogout)
        #expect(viewModel.logoutStep == nil)
    }

    @Test("a confirmed logout stops the offline sync and discards unsent changes")
    func confirmedLogout() async {
        var wasSyncStopped = false
        factory.mockLogout.onExecute = { [factory] in
            wasSyncStopped = factory.mockOfflineCacheSync.isStopped
        }
        let viewModel = makeViewModel()

        await viewModel.logout()

        #expect(wasSyncStopped)
        #expect(factory.mockLogout.discardedUnsentChanges == [true])
        #expect(viewModel.errorMessage == nil)
    }

    @Test("a change that arrives while the confirmation is open is not deleted without a warning")
    func changeArrivesDuringConfirmation() async {
        let viewModel = makeViewModel()
        await viewModel.prepareLogout()
        viewModel.isConfirmingLogout = false
        factory.mockOfflineBookmarkSync.count = 1

        await viewModel.logout()

        #expect(factory.mockLogout.executeCalled == false)
        #expect(viewModel.unsentChangesCount == 1)
        #expect(viewModel.isConfirmingLogout)

        await viewModel.logout()
        #expect(factory.mockLogout.discardedUnsentChanges == [true])
    }

    @Test("nothing is asked or deleted once an expired session signed the user out")
    func sessionExpiresWhilePreparing() async {
        factory.mockSettingsRepository.hasFinishedSetup = false
        let viewModel = makeViewModel()

        await viewModel.prepareLogout()
        await viewModel.logout()

        #expect(viewModel.isConfirmingLogout == false)
        #expect(factory.mockLogout.executeCalled == false)
    }

    @Test("a failed logout is reported and can be tried again")
    func failedLogout() async {
        factory.mockLogout.result = .failure(TestError.networkError)
        let viewModel = makeViewModel()

        await viewModel.logout()

        #expect(viewModel.errorMessage != nil)
        #expect(viewModel.logoutStep == nil)
    }

    private func makeViewModel() -> SettingsServerViewModel {
        let viewModel = SettingsServerViewModel(factory)
        viewModel.endpoint = "http://192.168.1.205:8000"
        return viewModel
    }
}
