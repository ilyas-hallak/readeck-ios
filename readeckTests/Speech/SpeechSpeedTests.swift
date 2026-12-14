import Testing
import AVFoundation
@testable import readeck

/// Guards the mapping between the user-facing speed multiplier (1x = normal
/// speaking speed) and the raw `AVSpeechUtterance.rate`, which are not the
/// same scale: `AVSpeechUtteranceDefaultSpeechRate` (0.5) is normal speed,
/// not 0.5x. See cb#55.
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

    @Test("Engine rates stay within the min/max the API allows")
    func ratesStayWithinEngineBounds() {
        for multiplier in SpeechSpeed.availableMultipliers {
            let rate = SpeechSpeed.rate(forMultiplier: multiplier)
            #expect(rate >= AVSpeechUtteranceMinimumSpeechRate)
            #expect(rate <= AVSpeechUtteranceMaximumSpeechRate)
        }
    }

    @Test("A legacy rate of 0.5 (the old default) migrates to 1x")
    func legacyDefaultMigratesToNewDefault() {
        #expect(SpeechSpeed.closestMultiplier(forLegacyRate: 0.5) == 1.0)
    }

    @Test("A legacy rate of 1.0 migrates to the closest available multiplier, 2x")
    func legacyFastRateMigratesToClosestMultiplier() {
        #expect(SpeechSpeed.closestMultiplier(forLegacyRate: 1.0) == 2.0)
    }

    @Test("A legacy rate of 0.25 migrates to the closest available multiplier, 0.75x")
    func legacySlowRateMigratesToClosestMultiplier() {
        #expect(SpeechSpeed.closestMultiplier(forLegacyRate: 0.25) == 0.75)
    }

    @Test("Every available multiplier gets a label that matches its value")
    func labelsMatchTheirMultiplier() {
        let labels = SpeechSpeed.availableMultipliers.map { SpeechSpeed.label(forMultiplier: $0) }
        #expect(labels == ["0.75x", "1x", "1.25x", "1.5x", "1.75x", "2x"])
    }
}
