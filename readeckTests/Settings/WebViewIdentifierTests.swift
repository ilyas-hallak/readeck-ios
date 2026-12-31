import Testing
@testable import readeck

@Suite("Settings.webViewIdentifier")
struct WebViewIdentifierTests {
    @Test("The first font size a user picks reloads the article", arguments: [14.0, 16, 18, 20])
    func firstFontSize(picked: Double) {
        var settings = Settings()
        settings.fontSize = .medium
        let before = settings.webViewIdentifier

        settings.fontSizeNumeric = picked

        #expect(settings.webViewIdentifier != before)
    }
}
