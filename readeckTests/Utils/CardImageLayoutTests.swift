import SwiftUI
import Testing
@testable import readeck

@Suite("Card image layout")
@MainActor
struct CardImageLayoutTests {
    @Test("The image never widens the card", arguments: [
        CGSize(width: 1400, height: 359),
        CGSize(width: 800, height: 600),
        CGSize(width: 300, height: 1200),
        CGSize(width: 40, height: 40)
    ])
    func keepsAvailableWidth(imageSize: CGSize) {
        let image = UIGraphicsImageRenderer(size: imageSize).image { _ in }
        let host = UIHostingController(
            rootView: Image(uiImage: image).resizable().croppedToAvailableWidth(height: 140)
        )

        let size = host.sizeThatFits(in: CGSize(width: 361, height: 1000))

        #expect(size == CGSize(width: 361, height: 140))
    }
}
