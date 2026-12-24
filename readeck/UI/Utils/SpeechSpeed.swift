import AVFoundation

/// Maps the user-facing speed multiplier (1x = normal speaking speed) to the
/// raw `AVSpeechUtterance.rate`.
enum SpeechSpeed {
    static let defaultMultiplier: Float = 1.0

    /// The engine's scale is not linear: 0.5 is normal speed, but 0.75 already speaks
    /// about 2.5x and 1.0 about 4x as fast. These rates were measured on the length of
    /// the rendered audio, with the same result for the English and German system voice.
    private static let steps: [(multiplier: Float, rate: Float)] = [
        (0.75, 0.23),
        (1.0, AVSpeechUtteranceDefaultSpeechRate),
        (1.25, 0.54),
        (1.5, 0.59),
        (1.75, 0.63),
        (2.0, 0.67)
    ]

    static let availableMultipliers = steps.map(\.multiplier)

    static func rate(forMultiplier multiplier: Float) -> Float {
        steps.min { abs($0.multiplier - multiplier) < abs($1.multiplier - multiplier) }?.rate
            ?? AVSpeechUtteranceDefaultSpeechRate
    }

    /// Older versions stored the raw engine rate. Picks the step that sounds closest to it.
    static func closestMultiplier(forLegacyRate legacyRate: Float) -> Float {
        steps.min { abs($0.rate - legacyRate) < abs($1.rate - legacyRate) }?.multiplier ?? defaultMultiplier
    }

    /// Three significant digits, "%.2g" would turn 1.25 into "1.2".
    static func label(forMultiplier multiplier: Float) -> String {
        String(format: "%.3gx", multiplier)
    }
}
