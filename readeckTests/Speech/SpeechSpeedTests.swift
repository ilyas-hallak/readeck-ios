import Testing
import AVFoundation
@testable import readeck

@Suite("SpeechSpeed Tests")
struct SpeechSpeedTests {
    @Test("1x maps to the engine's normal speech rate")
    func defaultMultiplierMapsToNormalRate() {
        #expect(SpeechSpeed.rate(forMultiplier: 1.0) == AVSpeechUtteranceDefaultSpeechRate)
    }

    @Test("Higher multipliers map to higher engine rates")
    func multipliersIncreaseMonotonically() {
        let rates = SpeechSpeed.availableMultipliers.map { SpeechSpeed.rate(forMultiplier: $0) }
        #expect(rates == rates.sorted())
        #expect(Set(rates).count == rates.count)
    }

    @Test("The engine's scale is not linear, 2x stays well below the maximum rate")
    func doubleSpeedIsNotTheMaximumRate() {
        #expect(SpeechSpeed.rate(forMultiplier: 2.0) < 0.7)
    }

    @Test("Every old speed migrates to the step that sounds closest", arguments: [
        (Float(0.25), Float(0.75)), (0.5, 1.0), (0.75, 2.0), (1.0, 2.0), (1.25, 2.0)
    ])
    func legacyRateMigrates(legacyRate: Float, expected: Float) {
        #expect(SpeechSpeed.closestMultiplier(forLegacyRate: legacyRate) == expected)
    }

    @Test("Every available multiplier gets a label that matches its value")
    func labelsMatchTheirMultiplier() {
        let labels = SpeechSpeed.availableMultipliers.map { SpeechSpeed.label(forMultiplier: $0) }
        #expect(labels == ["0.75x", "1x", "1.25x", "1.5x", "1.75x", "2x"])
    }
}
