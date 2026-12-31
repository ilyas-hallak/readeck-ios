import Foundation
import Combine
@testable import readeck

class TestUseCaseFactory: UseCaseFactory {
    // Configurable mocks — tests set these before creating ViewModels
    let mockGetBookmarks = ConfigurableGetBookmarksUseCase()
    let mockUpdateBookmark = ConfigurableUpdateBookmarkUseCase()
    let mockDeleteBookmark = ConfigurableDeleteBookmarkUseCase()
    let mockGetBookmark = ConfigurableGetBookmarkUseCase()
    let mockGetBookmarkArticle = ConfigurableGetBookmarkArticleUseCase()
    let mockLogin = ConfigurableLoginUseCase()
    let mockCheckReachability = ConfigurableCheckServerReachabilityUseCase()
    let mockCreateBookmark = ConfigurableCreateBookmarkUseCase()
    let mockSettingsRepository = MockSettingsRepository()
    let mockSummarizeArticle = ConfigurableSummarizeArticleUseCase()
    let mockGetCachedArticle = ConfigurableGetCachedArticleUseCase()
    let mockUpdateCachedHighlights = RecordingUpdateCachedHighlightsUseCase()
    let mockGetCachedBookmarks = ConfigurableGetCachedBookmarksUseCase()
    let mockGetCachedBookmarkDetail = ConfigurableGetCachedBookmarkDetailUseCase()
    let mockGetAnnotations = ConfigurableGetBookmarkAnnotationsUseCase()
    let mockCreateAnnotation = ConfigurableCreateAnnotationUseCase()
    let mockUpdateAnnotation = ConfigurableUpdateAnnotationUseCase()
    let mockDeleteAnnotation = ConfigurableDeleteAnnotationUseCase()
    let mockLogout = ConfigurableLogoutUseCase()
    let mockOfflineCacheSync = RecordingOfflineCacheSyncUseCase()
    let mockOfflineBookmarkSync = ConfigurableOfflineBookmarkSyncUseCase()
    let mockUpdateUnreadBadge = ConfigurableUpdateUnreadBadgeUseCase()
    let mockExportArticlePDF = ConfigurableExportArticlePDFUseCase()
    let mockNetworkMonitor = MockNetworkMonitorUseCase()
    let mockGetServerInfo = ConfigurableGetServerInfoUseCase()
    let mockDetectLoginMethod = ConfigurableDetectLoginMethodUseCase()
    let mockCreateShareLink = ConfigurableCreateShareLinkUseCase()
    let mockShareByEmail = ConfigurableShareByEmailUseCase()
    let mockSaveSettings = ConfigurableSaveSettingsUseCase()
    let mockSyncPendingBookmarkChanges = MockSyncPendingBookmarkChangesUseCase()

    // Configurable use cases
    func makeLoginUseCase() -> PLoginUseCase { mockLogin }
    func makeGetBookmarksUseCase() -> PGetBookmarksUseCase { mockGetBookmarks }
    func makeGetBookmarkUseCase() -> PGetBookmarkUseCase { mockGetBookmark }
    func makeGetBookmarkArticleUseCase() -> PGetBookmarkArticleUseCase { mockGetBookmarkArticle }
    func makeUpdateBookmarkUseCase() -> PUpdateBookmarkUseCase { mockUpdateBookmark }
    func makeDeleteBookmarkUseCase() -> PDeleteBookmarkUseCase { mockDeleteBookmark }
    func makeCreateBookmarkUseCase() -> PCreateBookmarkUseCase { mockCreateBookmark }
    func makeCheckServerReachabilityUseCase() -> PCheckServerReachabilityUseCase { mockCheckReachability }
    func makeGetServerInfoUseCase() -> PGetServerInfoUseCase { mockGetServerInfo }
    func makeDetectLoginMethodUseCase() -> PDetectLoginMethodUseCase { mockDetectLoginMethod }
    func makeGetCachedArticleUseCase() -> PGetCachedArticleUseCase { mockGetCachedArticle }
    func makeUpdateCachedHighlightsUseCase() -> PUpdateCachedHighlightsUseCase { mockUpdateCachedHighlights }
    func makeGetCachedBookmarksUseCase() -> PGetCachedBookmarksUseCase { mockGetCachedBookmarks }
    func makeGetCachedBookmarkDetailUseCase() -> PGetCachedBookmarkDetailUseCase { mockGetCachedBookmarkDetail }
    func makeGetBookmarkAnnotationsUseCase() -> PGetBookmarkAnnotationsUseCase { mockGetAnnotations }
    func makeCreateAnnotationUseCase() -> PCreateAnnotationUseCase { mockCreateAnnotation }
    func makeLogoutUseCase() -> PLogoutUseCase { mockLogout }
    func makeUpdateUnreadBadgeUseCase() -> PUpdateUnreadBadgeUseCase { mockUpdateUnreadBadge }
    func makeExportArticlePDFUseCase() -> PExportArticlePDFUseCase { mockExportArticlePDF }
    func makeCreateShareLinkUseCase() -> PCreateShareLinkUseCase { mockCreateShareLink }
    func makeShareByEmailUseCase() -> PShareByEmailUseCase { mockShareByEmail }
    func makeSaveSettingsUseCase() -> PSaveSettingsUseCase { mockSaveSettings }
    func makeSyncPendingBookmarkChangesUseCase() -> PSyncPendingBookmarkChangesUseCase { mockSyncPendingBookmarkChanges }

    // Non-configurable — use existing mocks from MockUseCaseFactory pattern
    func makeLoadSettingsUseCase() -> PLoadSettingsUseCase { MockLoadSettingsUseCase() }
    func makeSearchBookmarksUseCase() -> PSearchBookmarksUseCase { MockSearchBookmarksUseCase() }
    func makeSaveServerSettingsUseCase() -> PSaveServerSettingsUseCase { MockSaveServerSettingsUseCase() }
    func makeAddLabelsToBookmarkUseCase() -> PAddLabelsToBookmarkUseCase { MockAddLabelsToBookmarkUseCase() }
    func makeRemoveLabelsFromBookmarkUseCase() -> PRemoveLabelsFromBookmarkUseCase { MockRemoveLabelsFromBookmarkUseCase() }
    func makeGetLabelsUseCase() -> PGetLabelsUseCase { MockGetLabelsUseCase() }
    func makeCreateLabelUseCase() -> PCreateLabelUseCase { MockCreateLabelUseCase() }
    func makeSyncTagsUseCase() -> PSyncTagsUseCase { MockSyncTagsUseCase() }
    func makeAddTextToSpeechQueueUseCase() -> PAddTextToSpeechQueueUseCase { MockAddTextToSpeechQueueUseCase() }
    func makeOfflineBookmarkSyncUseCase() -> POfflineBookmarkSyncUseCase { mockOfflineBookmarkSync }
    func makeLoadCardLayoutUseCase() -> PLoadCardLayoutUseCase { MockLoadCardLayoutUseCase() }
    func makeSaveCardLayoutUseCase() -> PSaveCardLayoutUseCase { MockSaveCardLayoutUseCase() }
    func makeUpdateAnnotationUseCase() -> PUpdateAnnotationUseCase { mockUpdateAnnotation }
    func makeDeleteAnnotationUseCase() -> PDeleteAnnotationUseCase { mockDeleteAnnotation }
    func makeSettingsRepository() -> PSettingsRepository { mockSettingsRepository }
    func makeOfflineCacheSyncUseCase() -> POfflineCacheSyncUseCase { mockOfflineCacheSync }
    func makeNetworkMonitorUseCase() -> PNetworkMonitorUseCase { mockNetworkMonitor }
    func makeGetCacheSizeUseCase() -> PGetCacheSizeUseCase { MockGetCacheSizeUseCase() }
    func makeGetMaxCacheSizeUseCase() -> PGetMaxCacheSizeUseCase { MockGetMaxCacheSizeUseCase() }
    func makeUpdateMaxCacheSizeUseCase() -> PUpdateMaxCacheSizeUseCase { MockUpdateMaxCacheSizeUseCase() }
    func makeClearCacheUseCase() -> PClearCacheUseCase { MockClearCacheUseCase() }
    func makeApplyCacheSizeLimitUseCase() -> PApplyCacheSizeLimitUseCase { MockApplyCacheSizeLimitUseCase() }
    func makeLoginWithOAuthUseCase() -> PLoginWithOAuthUseCase { MockLoginWithOAuthUseCase() }
    func makeAuthRepository() -> PAuthRepository { MockAuthRepository() }
    func makeSummarizeArticleUseCase() -> PSummarizeArticleUseCase { mockSummarizeArticle }
}
