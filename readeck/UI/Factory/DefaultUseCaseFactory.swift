import Foundation

@MainActor
protocol UseCaseFactory {
    func makeLoginUseCase() -> PLoginUseCase
    func makeGetBookmarksUseCase() -> PGetBookmarksUseCase
    func makeGetBookmarkUseCase() -> PGetBookmarkUseCase
    func makeGetBookmarkArticleUseCase() -> PGetBookmarkArticleUseCase
    func makeSaveSettingsUseCase() -> PSaveSettingsUseCase
    func makeLoadSettingsUseCase() -> PLoadSettingsUseCase
    func makeUpdateBookmarkUseCase() -> PUpdateBookmarkUseCase
    func makeDeleteBookmarkUseCase() -> PDeleteBookmarkUseCase
    func makeCreateBookmarkUseCase() -> PCreateBookmarkUseCase
    func makeLogoutUseCase() -> PLogoutUseCase
    func makeSearchBookmarksUseCase() -> PSearchBookmarksUseCase
    func makeSaveServerSettingsUseCase() -> PSaveServerSettingsUseCase
    func makeAddLabelsToBookmarkUseCase() -> PAddLabelsToBookmarkUseCase
    func makeRemoveLabelsFromBookmarkUseCase() -> PRemoveLabelsFromBookmarkUseCase
    func makeGetLabelsUseCase() -> PGetLabelsUseCase
    func makeCreateLabelUseCase() -> PCreateLabelUseCase
    func makeSyncTagsUseCase() -> PSyncTagsUseCase
    func makeAddTextToSpeechQueueUseCase() -> PAddTextToSpeechQueueUseCase
    func makeOfflineBookmarkSyncUseCase() -> POfflineBookmarkSyncUseCase
    func makeLoadCardLayoutUseCase() -> PLoadCardLayoutUseCase
    func makeSaveCardLayoutUseCase() -> PSaveCardLayoutUseCase
    func makeCheckServerReachabilityUseCase() -> PCheckServerReachabilityUseCase
    func makeGetServerInfoUseCase() -> PGetServerInfoUseCase
    func makeDetectLoginMethodUseCase() -> PDetectLoginMethodUseCase
    func makeGetBookmarkAnnotationsUseCase() -> PGetBookmarkAnnotationsUseCase
    func makeUpdateAnnotationUseCase() -> PUpdateAnnotationUseCase
    func makeDeleteAnnotationUseCase() -> PDeleteAnnotationUseCase
    func makeSettingsRepository() -> PSettingsRepository
    func makeOfflineCacheSyncUseCase() -> POfflineCacheSyncUseCase
    func makeNetworkMonitorUseCase() -> PNetworkMonitorUseCase
    func makeGetCachedBookmarksUseCase() -> PGetCachedBookmarksUseCase
    func makeGetCachedArticleUseCase() -> PGetCachedArticleUseCase
    func makeUpdateCachedHighlightsUseCase() -> PUpdateCachedHighlightsUseCase
    func makeGetCachedBookmarkDetailUseCase() -> PGetCachedBookmarkDetailUseCase
    func makeCreateAnnotationUseCase() -> PCreateAnnotationUseCase
    func makeGetCacheSizeUseCase() -> PGetCacheSizeUseCase
    func makeGetMaxCacheSizeUseCase() -> PGetMaxCacheSizeUseCase
    func makeUpdateMaxCacheSizeUseCase() -> PUpdateMaxCacheSizeUseCase
    func makeClearCacheUseCase() -> PClearCacheUseCase
    func makeApplyCacheSizeLimitUseCase() -> PApplyCacheSizeLimitUseCase
    func makeLoginWithOAuthUseCase() -> PLoginWithOAuthUseCase
    func makeAuthRepository() -> PAuthRepository
    func makeSummarizeArticleUseCase() -> PSummarizeArticleUseCase
    func makeUpdateUnreadBadgeUseCase() -> PUpdateUnreadBadgeUseCase
    func makeExportArticlePDFUseCase() -> PExportArticlePDFUseCase
    func makeCreateShareLinkUseCase() -> PCreateShareLinkUseCase
    func makeShareByEmailUseCase() -> PShareByEmailUseCase
    func makeSyncPendingBookmarkChangesUseCase() -> PSyncPendingBookmarkChangesUseCase
}

@MainActor
final class DefaultUseCaseFactory: UseCaseFactory {
    // One shared session, configured with timeouts, for the whole app.
    private let httpSession: HTTPSession = HTTPSessionFactory.makeDefault()
    // Content requests fail fast while the user chose to go offline. Token refresh and
    // the reachability check keep the raw session, so they still reach the server.
    private lazy var gatedHTTPSession: HTTPSession = OfflineGatedHTTPSession(
        base: httpSession,
        isForcedOffline: networkMonitorRepository.isForcedOffline
    )
    private lazy var tokenProvider = KeychainTokenProvider(session: httpSession)
    private lazy var api: PAPI = API(tokenProvider: tokenProvider, session: gatedHTTPSession)
    private lazy var profileApiClient: PProfileApiClient = ProfileApiClient(tokenProvider: tokenProvider, session: gatedHTTPSession)
    private lazy var getUserProfileUseCase: PGetUserProfileUseCase = GetUserProfileUseCase(profileApiClient: profileApiClient)
    private lazy var authRepository: PAuthRepository = AuthRepository(api: api, settingsRepository: settingsRepository, getUserProfileUseCase: getUserProfileUseCase)
    private lazy var bookmarksRepository: PBookmarksRepository = BookmarksRepository(api: api)
    private lazy var settingsRepository: PSettingsRepository = SettingsRepository(tokenProvider: tokenProvider)
    private lazy var infoApiClient: PInfoApiClient = InfoApiClient(tokenProvider: tokenProvider, session: httpSession)
    private lazy var serverInfoRepository: PServerInfoRepository = ServerInfoRepository(apiClient: infoApiClient)
    private lazy var annotationsRepository: PAnnotationsRepository = AnnotationsRepository(api: api)
    private lazy var labelsRepository: PLabelsRepository = LabelsRepository(api: api, accountProvider: accountProvider)
    private let accountProvider: PCurrentAccountProvider = KeychainAccountProvider()
    private lazy var accountDataRepository: PAccountDataRepository = AccountDataRepository(accountProvider: accountProvider)
    private let offlineCacheRepository: POfflineCacheRepository = OfflineCacheRepository()
    private let networkMonitorRepository: PNetworkMonitorRepository = NetworkMonitorRepository()
    private lazy var pendingBookmarkChangesRepository: PPendingBookmarkChangesRepository = PendingBookmarkChangesRepository(
        bookmarksRepository: bookmarksRepository,
        networkMonitorRepository: networkMonitorRepository,
        accountProvider: accountProvider
    )
    // Shared, so the settings screen shows a sync started at launch and none runs twice.
    private lazy var offlineCacheSyncUseCase: POfflineCacheSyncUseCase = OfflineCacheSyncUseCase(
        offlineCacheRepository: offlineCacheRepository,
        bookmarksRepository: bookmarksRepository,
        settingsRepository: settingsRepository,
        pendingChangesRepository: pendingBookmarkChangesRepository
    )
    // Shares the token provider, one of its own would keep the token of a signed-out account.
    private lazy var offlineSyncManager = OfflineSyncManager(
        api: API(tokenProvider: tokenProvider, session: httpSession),
        accountProvider: accountProvider
    )
    private lazy var summarizationRepository: PSummarizationRepository = SummarizationRepository()
    private let appBadgeService: PAppBadgeService = AppBadgeService()

    static let shared = DefaultUseCaseFactory()

    private init() {}

    func makeLoginUseCase() -> PLoginUseCase {
        LoginUseCase(repository: authRepository)
    }

    func makeGetBookmarksUseCase() -> PGetBookmarksUseCase {
        GetBookmarksUseCase(repository: bookmarksRepository, pendingChangesRepository: pendingBookmarkChangesRepository)
    }

    func makeGetBookmarkUseCase() -> PGetBookmarkUseCase {
        GetBookmarkUseCase(repository: bookmarksRepository, pendingChangesRepository: pendingBookmarkChangesRepository)
    }

    func makeGetBookmarkArticleUseCase() -> PGetBookmarkArticleUseCase {
        GetBookmarkArticleUseCase(repository: bookmarksRepository)
    }

    func makeSaveSettingsUseCase() -> PSaveSettingsUseCase {
        SaveSettingsUseCase(settingsRepository: settingsRepository)
    }

    func makeLoadSettingsUseCase() -> PLoadSettingsUseCase {
        LoadSettingsUseCase(authRepository: authRepository)
    }

    func makeUpdateBookmarkUseCase() -> PUpdateBookmarkUseCase {
        UpdateBookmarkUseCase(repository: bookmarksRepository, pendingChangesRepository: pendingBookmarkChangesRepository)
    }

    func makeLogoutUseCase() -> PLogoutUseCase {
        LogoutUseCase(
            authRepository: authRepository,
            settingsRepository: settingsRepository,
            accountDataRepository: accountDataRepository,
            badgeService: appBadgeService,
            speechQueue: SpeechQueue.shared
        )
    }

    func makeDeleteBookmarkUseCase() -> PDeleteBookmarkUseCase {
        DeleteBookmarkUseCase(repository: bookmarksRepository)
    }

    func makeCreateBookmarkUseCase() -> PCreateBookmarkUseCase {
        CreateBookmarkUseCase(repository: bookmarksRepository)
    }

    func makeSearchBookmarksUseCase() -> PSearchBookmarksUseCase {
        SearchBookmarksUseCase(repository: bookmarksRepository, pendingChangesRepository: pendingBookmarkChangesRepository)
    }

    func makeSaveServerSettingsUseCase() -> PSaveServerSettingsUseCase {
        SaveServerSettingsUseCase(repository: settingsRepository)
    }

    func makeAddLabelsToBookmarkUseCase() -> PAddLabelsToBookmarkUseCase {
        AddLabelsToBookmarkUseCase(pendingChangesRepository: pendingBookmarkChangesRepository)
    }

    func makeRemoveLabelsFromBookmarkUseCase() -> PRemoveLabelsFromBookmarkUseCase {
        RemoveLabelsFromBookmarkUseCase(pendingChangesRepository: pendingBookmarkChangesRepository)
    }

    func makeGetLabelsUseCase() -> PGetLabelsUseCase {
        GetLabelsUseCase(labelsRepository: labelsRepository)
    }

    func makeCreateLabelUseCase() -> PCreateLabelUseCase {
        CreateLabelUseCase(labelsRepository: labelsRepository)
    }

    func makeSyncTagsUseCase() -> PSyncTagsUseCase {
        SyncTagsUseCase(labelsRepository: labelsRepository)
    }

    func makeAddTextToSpeechQueueUseCase() -> PAddTextToSpeechQueueUseCase {
        AddTextToSpeechQueueUseCase()
    }

    func makeOfflineBookmarkSyncUseCase() -> POfflineBookmarkSyncUseCase {
        OfflineBookmarkSyncUseCase(syncManager: offlineSyncManager)
    }

    func makeLoadCardLayoutUseCase() -> PLoadCardLayoutUseCase {
        LoadCardLayoutUseCase(settingsRepository: settingsRepository)
    }

    func makeSaveCardLayoutUseCase() -> PSaveCardLayoutUseCase {
        SaveCardLayoutUseCase(settingsRepository: settingsRepository)
    }

    func makeCheckServerReachabilityUseCase() -> PCheckServerReachabilityUseCase {
        CheckServerReachabilityUseCase(repository: serverInfoRepository)
    }

    func makeGetServerInfoUseCase() -> PGetServerInfoUseCase {
        GetServerInfoUseCase(repository: serverInfoRepository)
    }

    func makeDetectLoginMethodUseCase() -> PDetectLoginMethodUseCase {
        DetectLoginMethodUseCase(repository: serverInfoRepository)
    }

    func makeGetBookmarkAnnotationsUseCase() -> PGetBookmarkAnnotationsUseCase {
        GetBookmarkAnnotationsUseCase(repository: annotationsRepository)
    }

    func makeUpdateAnnotationUseCase() -> PUpdateAnnotationUseCase {
        UpdateAnnotationUseCase(repository: annotationsRepository)
    }

    func makeDeleteAnnotationUseCase() -> PDeleteAnnotationUseCase {
        DeleteAnnotationUseCase(repository: annotationsRepository)
    }

    func makeSettingsRepository() -> PSettingsRepository {
        settingsRepository
    }

    func makeOfflineCacheSyncUseCase() -> POfflineCacheSyncUseCase {
        offlineCacheSyncUseCase
    }

    func makeSyncPendingBookmarkChangesUseCase() -> PSyncPendingBookmarkChangesUseCase {
        SyncPendingBookmarkChangesUseCase(repository: pendingBookmarkChangesRepository)
    }

    func makeNetworkMonitorUseCase() -> PNetworkMonitorUseCase {
        NetworkMonitorUseCase(repository: networkMonitorRepository)
    }

    func makeGetCachedBookmarksUseCase() -> PGetCachedBookmarksUseCase {
        GetCachedBookmarksUseCase(offlineCacheRepository: offlineCacheRepository)
    }

    func makeGetCachedArticleUseCase() -> PGetCachedArticleUseCase {
        GetCachedArticleUseCase(offlineCacheRepository: offlineCacheRepository)
    }

    func makeUpdateCachedHighlightsUseCase() -> PUpdateCachedHighlightsUseCase {
        UpdateCachedHighlightsUseCase(offlineCacheRepository: offlineCacheRepository)
    }

    func makeGetCachedBookmarkDetailUseCase() -> PGetCachedBookmarkDetailUseCase {
        GetCachedBookmarkDetailUseCase(offlineCacheRepository: offlineCacheRepository)
    }

    func makeCreateAnnotationUseCase() -> PCreateAnnotationUseCase {
        CreateAnnotationUseCase(repository: annotationsRepository)
    }

    func makeGetCacheSizeUseCase() -> PGetCacheSizeUseCase {
        GetCacheSizeUseCase(settingsRepository: settingsRepository)
    }

    func makeGetMaxCacheSizeUseCase() -> PGetMaxCacheSizeUseCase {
        GetMaxCacheSizeUseCase(settingsRepository: settingsRepository)
    }

    func makeUpdateMaxCacheSizeUseCase() -> PUpdateMaxCacheSizeUseCase {
        UpdateMaxCacheSizeUseCase(settingsRepository: settingsRepository)
    }

    func makeApplyCacheSizeLimitUseCase() -> PApplyCacheSizeLimitUseCase {
        ApplyCacheSizeLimitUseCase(settingsRepository: settingsRepository)
    }

    func makeClearCacheUseCase() -> PClearCacheUseCase {
        ClearCacheUseCase(settingsRepository: settingsRepository)
    }

    private lazy var oauthRepository: POAuthRepository = OAuthRepository(api: api)
    private lazy var oauthManager = OAuthManager(repository: oauthRepository)

    func makeLoginWithOAuthUseCase() -> PLoginWithOAuthUseCase {
        let coordinator = OAuthFlowCoordinator(manager: oauthManager)
        return LoginWithOAuthUseCase(oauthCoordinator: coordinator)
    }

    func makeAuthRepository() -> PAuthRepository {
        authRepository
    }

    func makeSummarizeArticleUseCase() -> PSummarizeArticleUseCase {
        SummarizeArticleUseCase(repository: summarizationRepository)
    }

    func makeUpdateUnreadBadgeUseCase() -> PUpdateUnreadBadgeUseCase {
        UpdateUnreadBadgeUseCase(
            settingsRepository: settingsRepository,
            getBookmarksUseCase: makeGetBookmarksUseCase(),
            badgeService: appBadgeService
        )
    }

    func makeExportArticlePDFUseCase() -> PExportArticlePDFUseCase {
        ExportArticlePDFUseCase(renderingService: WebKitPDFRenderingService())
    }

    func makeCreateShareLinkUseCase() -> PCreateShareLinkUseCase {
        CreateShareLinkUseCase(repository: bookmarksRepository)
    }

    func makeShareByEmailUseCase() -> PShareByEmailUseCase {
        ShareByEmailUseCase(repository: bookmarksRepository)
    }
}
