import Testing
import Foundation
@testable import readeck

@Suite("LogoutUseCase")
struct LogoutUseCaseTests {
    private let authRepository = ConfigurableAuthRepository()
    private let settingsRepository = RecordingSettingsRepository()
    private let accountDataRepository = RecordingAccountDataRepository()
    private let badgeService = RecordingBadgeService()
    private let speechQueue = RecordingSpeechQueue()

    private func makeSUT() -> LogoutUseCase {
        LogoutUseCase(
            authRepository: authRepository,
            settingsRepository: settingsRepository,
            accountDataRepository: accountDataRepository,
            badgeService: badgeService,
            speechQueue: speechQueue
        )
    }

    @Test("Logging out removes the account's data and returns to the setup", arguments: [true, false])
    func removesAccountData(discardingUnsentChanges: Bool) async throws {
        try await makeSUT().execute(discardingUnsentChanges: discardingUnsentChanges)

        // Again after the token was revoked, but then never the unsent changes.
        #expect(accountDataRepository.deletions == [discardingUnsentChanges, false])
        #expect(settingsRepository.clearCacheCount == 1)
        #expect(await speechQueue.clearCount == 1)
        #expect(badgeService.badgeCount == 0)
        #expect(authRepository.logoutCallCount == 1)
        #expect(settingsRepository.hasFinishedSetup == false)
    }

    @Test("The data is deleted before and after the credentials are cleared")
    func deletesAroundTheLogout() async throws {
        var steps: [String] = []
        accountDataRepository.onDelete = { steps.append("delete") }
        authRepository.onLogout = { steps.append("logout") }

        try await makeSUT().execute(discardingUnsentChanges: true)

        #expect(steps == ["delete", "logout", "delete"])
    }

    @Test("The user stays signed in when the data could not be deleted")
    func staysSignedInWhenDeletingFails() async throws {
        accountDataRepository.error = TestError.networkError

        await #expect(throws: TestError.self) {
            try await makeSUT().execute(discardingUnsentChanges: true)
        }

        #expect(authRepository.logoutCallCount == 0)
        #expect(settingsRepository.hasFinishedSetup)
    }

    @Test("execute propagates a failing repository logout")
    func executePropagatesRepositoryError() async throws {
        authRepository.logoutError = APIError.serverError(500)

        await #expect(throws: APIError.serverError(500)) {
            try await makeSUT().execute(discardingUnsentChanges: true)
        }
    }
}
