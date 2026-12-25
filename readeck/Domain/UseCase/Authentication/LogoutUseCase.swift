//
//  LogoutUseCase.swift
//  readeck
//
//  Created by Ilyas Hallak on 29.06.25.
//

import Foundation

protocol PLogoutUseCase: Sendable {
    /// Signs out and removes the account's data from the device. Changes the server does not
    /// have yet are only deleted with `discardingUnsentChanges`, otherwise they wait for the next sign-in.
    func execute(discardingUnsentChanges: Bool) async throws
}

final class LogoutUseCase: PLogoutUseCase {
    private let authRepository: PAuthRepository
    private let settingsRepository: PSettingsRepository
    private let accountDataRepository: PAccountDataRepository
    private let badgeService: PAppBadgeService
    private let speechQueue: PSpeechQueue

    init(
        authRepository: PAuthRepository,
        settingsRepository: PSettingsRepository,
        accountDataRepository: PAccountDataRepository,
        badgeService: PAppBadgeService,
        speechQueue: PSpeechQueue
    ) {
        self.authRepository = authRepository
        self.settingsRepository = settingsRepository
        self.accountDataRepository = accountDataRepository
        self.badgeService = badgeService
        self.speechQueue = speechQueue
    }

    func execute(discardingUnsentChanges: Bool) async throws {
        // Data first: if deleting fails, the user stays signed in and can try again.
        try await accountDataRepository.deleteAccountData(includingUnsentChanges: discardingUnsentChanges)
        try await settingsRepository.clearCache()
        await speechQueue.clear()

        try await authRepository.logout()
        // Revoking the token takes a moment, answers that arrived meanwhile were stored again.
        try? await accountDataRepository.deleteAccountData(includingUnsentChanges: false)
        await badgeService.setBadgeCount(0)
        try await settingsRepository.saveHasFinishedSetup(false)
    }
}
