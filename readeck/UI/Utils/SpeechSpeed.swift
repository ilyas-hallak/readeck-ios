import AVFoundation

/// Maps the user-facing speed multiplier (1x = normal speaking speed) to the
/// raw `AVSpeechUtterance.rate`. The two are not the same scale:
/// `AVSpeechUtteranceDefaultSpeechRate` (0.5) is normal speed, not 0.5x.
enum SpeechSpeed {
    static let defaultMultiplier: Float = 1.0
    static let availableMultipliers: [Float] = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0]

    static func rate(forMultiplier multiplier: Float) -> Float {
        let rate = AVSpeechUtteranceDefaultSpeechRate * multiplier
        return min(max(rate, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
    }

    /// Converts a rate saved under the old scale, where the raw engine rate
    /// was stored and shown directly as "<rate>x", to the closest multiplier
    /// on the new scale, so a stored speed survives the migration.
    static func closestMultiplier(forLegacyRate legacyRate: Float) -> Float {
        guard AVSpeechUtteranceDefaultSpeechRate > 0 else { return defaultMultiplier }
        let actualMultiplier = legacyRate / AVSpeechUtteranceDefaultSpeechRate
        return availableMultipliers.min { abs($0 - actualMultiplier) < abs($1 - actualMultiplier) } ?? defaultMultiplier
    }

    /// "%.2g" drops a digit on values with 3 significant figures, turning
    /// 1.25 into "1.2" and 1.75 into "1.8"; 3 significant figures covers
    /// every multiplier above.
    static func label(forMultiplier multiplier: Float) -> String {
        String(format: "%.3gx", multiplier)
    }
}
