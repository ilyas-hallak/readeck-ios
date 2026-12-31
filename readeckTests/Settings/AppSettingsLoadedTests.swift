import Testing
@testable import readeck

@MainActor
@Suite("AppSettings loading")
struct AppSettingsLoadedTests {
    @Test("Counts as loaded after the first load, also without saved settings")
    func loadedAfterFirstLoad() {
        let appSettings = AppSettings()
        #expect(!appSettings.isLoaded)

        appSettings.settings = nil

        #expect(appSettings.isLoaded)
    }
}
