import Foundation
import UIKit
import AVFoundation

@MainActor
@Observable
final class TTSManager: NSObject, AVSpeechSynthesizerDelegate {
    private let logger = Logger.general
    static let shared = TTSManager()
    private var synthesizer = AVSpeechSynthesizer()
    private let voiceManager = VoiceManager.shared

    var isSpeaking = false
    var currentUtterance = ""
    var progress = 0.0
    var totalUtterances = 0
    var currentUtteranceIndex = 0
    var articleProgress = 0.0
    var volume: Float = 1.0
    var speedMultiplier: Float = SpeechSpeed.defaultMultiplier

    var currentCharacterIndex = 0
    var totalCharacterCount = 0
    var onPositionUpdate: ((Int) -> Void)?

    private var currentFullText = ""
    private var currentLanguage = "en-US"
    private var currentStartOffset = 0
    /// The utterance whose end counts. Stopping one to restart it at another position or
    /// speed still reports it as finished or cancelled, and that must not end the article.
    private var activeUtterance: AVSpeechUtterance?

    @ObservationIgnored private lazy var nowPlayingManager = NowPlayingManager.shared

    var onUtteranceFinished: (() -> Void)?
    var onUtteranceCancelled: (() -> Void)?

    override private init() {
        super.init()
        synthesizer.delegate = self
        configureAudioSession()
        loadSettings()
    }

    private func configureAudioSession() {
        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playback, mode: .spokenAudio, options: [.mixWithOthers, .duckOthers, .allowBluetooth, .allowBluetoothA2DP])
            try audioSession.setActive(true)
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleAppDidEnterBackground),
                name: UIApplication.didEnterBackgroundNotification,
                object: nil
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleAppWillEnterForeground),
                name: UIApplication.willEnterForegroundNotification,
                object: nil
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleAudioInterruption),
                name: AVAudioSession.interruptionNotification,
                object: nil
            )
        } catch {
            logger.error("Failed to configure audio session: \(error.localizedDescription)")
        }
    }

    private func ensureSynthesizerReady() {
        // Re-activate audio session (may have been interrupted by iOS Settings)
        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            logger.error("Audio session reactivation failed: \(error.localizedDescription)")
        }
    }

    private func resetSynthesizer() {
        let old = synthesizer
        old.delegate = nil
        old.stopSpeaking(at: .immediate)
        synthesizer = AVSpeechSynthesizer()
        synthesizer.delegate = self
    }

    func speak(text: String, language: String, utteranceIndex: Int = 0, totalUtterances: Int = 1, startFromCharacter: Int = 0) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !text.isEmpty else { return }

        ensureSynthesizerReady()

        activeUtterance = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }

        self.currentFullText = text
        self.currentLanguage = language
        self.currentStartOffset = startFromCharacter
        self.totalCharacterCount = text.count
        self.currentCharacterIndex = startFromCharacter
        self.isSpeaking = true
        self.currentUtterance = text
        self.currentUtteranceIndex = utteranceIndex
        self.totalUtterances = totalUtterances
        self.updateProgress()
        self.articleProgress = text.isEmpty ? 0 : Double(startFromCharacter) / Double(text.count)

        let textToSpeak: String
        if startFromCharacter > 0 && startFromCharacter < text.count {
            let startIndex = text.index(text.startIndex, offsetBy: startFromCharacter)
            textToSpeak = String(text[startIndex...])
        } else {
            textToSpeak = text
        }

        let utterance = AVSpeechUtterance(string: textToSpeak)
        utterance.voice = voiceManager.getVoice(for: language)
        utterance.rate = SpeechSpeed.rate(forMultiplier: speedMultiplier)
        utterance.pitchMultiplier = 1.0
        utterance.volume = volume
        activeUtterance = utterance
        synthesizer.speak(utterance)
    }

    func updateNowPlaying(title: String, source: String?, imageUrl: String?) {
        nowPlayingManager.updateNowPlayingInfo(
            title: title,
            source: source,
            imageUrl: imageUrl,
            duration: estimatedDuration(for: currentFullText.count),
            currentTime: estimatedCurrentTime()
        )
    }

    private func updateProgress() {
        if totalUtterances > 0 {
            progress = Double(currentUtteranceIndex) / Double(totalUtterances)
        } else {
            progress = 0.0
        }
    }

    func setVolume(_ newVolume: Float) {
        volume = newVolume
        saveSettings()
        restartIfSpeaking()
    }

    func setSpeedMultiplier(_ newMultiplier: Float) {
        speedMultiplier = newMultiplier
        saveSettings()
        restartIfSpeaking()
    }

    private func restartIfSpeaking() {
        guard synthesizer.isSpeaking || synthesizer.isPaused else { return }
        speak(
            text: currentFullText,
            language: currentLanguage,
            utteranceIndex: currentUtteranceIndex,
            totalUtterances: totalUtterances,
            startFromCharacter: currentCharacterIndex
        )
    }

    private func loadSettings() {
        let defaults = UserDefaults.standard
        if let savedVolume = defaults.value(forKey: "tts_volume") as? Float {
            volume = savedVolume
        }
        if let savedMultiplier = defaults.value(forKey: "tts_speed_multiplier") as? Float {
            speedMultiplier = savedMultiplier
        } else if let legacyRate = defaults.value(forKey: "tts_rate") as? Float {
            // Older versions stored the raw engine rate.
            speedMultiplier = SpeechSpeed.closestMultiplier(forLegacyRate: legacyRate)
            defaults.set(speedMultiplier, forKey: "tts_speed_multiplier")
            defaults.removeObject(forKey: "tts_rate")
        }
    }

    private func saveSettings() {
        let defaults = UserDefaults.standard
        defaults.set(volume, forKey: "tts_volume")
        defaults.set(speedMultiplier, forKey: "tts_speed_multiplier")
    }

    // MARK: - Seek

    func seek(toCharacter index: Int) {
        guard !currentFullText.isEmpty else { return }
        let clampedIndex = max(0, min(index, currentFullText.count))
        speak(
            text: currentFullText,
            language: currentLanguage,
            utteranceIndex: currentUtteranceIndex,
            totalUtterances: totalUtterances,
            startFromCharacter: clampedIndex
        )
    }

    func seekBack(seconds: Double = 30) {
        let charsPerSecond = estimatedCharactersPerSecond()
        let charsToSkip = Int(seconds * charsPerSecond)
        let targetIndex = max(0, currentCharacterIndex - charsToSkip)
        seek(toCharacter: targetIndex)
    }

    func seekForward(seconds: Double = 30) {
        let charsPerSecond = estimatedCharactersPerSecond()
        let charsToSkip = Int(seconds * charsPerSecond)
        let targetIndex = min(currentFullText.count, currentCharacterIndex + charsToSkip)
        seek(toCharacter: targetIndex)
    }

    func estimatedCharactersPerSecond() -> Double {
        // 1x (normal speaking speed) ≈ 15 chars/sec, scaled with the multiplier.
        Double(speedMultiplier) * 15.0
    }

    func estimatedDuration(for totalChars: Int) -> TimeInterval {
        let cps = estimatedCharactersPerSecond()
        return cps > 0 ? Double(totalChars) / cps : 0
    }

    func estimatedCurrentTime() -> TimeInterval {
        let cps = estimatedCharactersPerSecond()
        return cps > 0 ? Double(currentCharacterIndex) / cps : 0
    }

    func pause() {
        dispatchPrecondition(condition: .onQueue(.main))
        synthesizer.pauseSpeaking(at: .immediate)
        isSpeaking = false
        onPositionUpdate?(currentCharacterIndex)
        nowPlayingManager.updateNowPlayingPlaybackState(isPlaying: false)
    }

    func resume() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard synthesizer.isPaused else { return }
        synthesizer.continueSpeaking()
        isSpeaking = true
        nowPlayingManager.updateNowPlayingPlaybackState(isPlaying: true)
    }

    func stop() {
        dispatchPrecondition(condition: .onQueue(.main))
        activeUtterance = nil
        synthesizer.stopSpeaking(at: .immediate)
        isSpeaking = false
        currentUtterance = ""
        articleProgress = 0.0
        updateProgress()
        onPositionUpdate?(currentCharacterIndex)
        nowPlayingManager.clearNowPlaying()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let finished = ObjectIdentifier(utterance)
        MainThread.run { [weak self] in
            guard let self, self.endActiveUtterance(finished) else { return }
            // Only update state if the synthesizer isn't already speaking a new utterance
            if !self.synthesizer.isSpeaking {
                self.isSpeaking = false
                self.currentUtterance = ""
                self.articleProgress = 1.0
            }
            self.currentUtteranceIndex += 1
            self.updateProgress()
            self.onUtteranceFinished?()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let cancelled = ObjectIdentifier(utterance)
        MainThread.run { [weak self] in
            guard let self, self.endActiveUtterance(cancelled) else { return }
            // Only update state if the synthesizer isn't already speaking a new utterance
            if !self.synthesizer.isSpeaking {
                self.isSpeaking = false
                self.currentUtterance = ""
                self.articleProgress = 0.0
            }
            self.onUtteranceCancelled?()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance) {
        MainThread.run { [weak self] in
            self?.isSpeaking = false
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didContinue utterance: AVSpeechUtterance) {
        MainThread.run { [weak self] in
            self?.isSpeaking = true
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        let spoken = characterRange.location + characterRange.length

        // currentStartOffset/currentFullText must be read inside the hop, not
        // captured before it: a plain DispatchQueue.main.async always defers,
        // so a seek() landing on the main actor between the callback firing
        // and the closure running would otherwise combine this callback's
        // `spoken` count with the seek's new offset/text. MainThread.run runs
        // synchronously when already on the main thread, which AVSpeechSynthesizer
        // does in practice, so the read happens at the same moment `spoken` does.
        // A callback that truly fired off the main thread would still hop and
        // could race, same residual risk as every other callback hop here.
        MainThread.run { [weak self] in
            guard let self else { return }
            let absolutePosition = self.currentStartOffset + spoken
            let total = self.currentFullText.count
            self.currentCharacterIndex = absolutePosition
            if total > 0 {
                self.articleProgress = min(Double(absolutePosition) / Double(total), 1.0)
            }
            self.onPositionUpdate?(absolutePosition)
            self.nowPlayingManager.updateNowPlayingPosition()
        }
    }

    /// Returns false for an utterance that was replaced or stopped on purpose.
    private func endActiveUtterance(_ id: ObjectIdentifier) -> Bool {
        guard let activeUtterance, ObjectIdentifier(activeUtterance) == id else { return false }
        self.activeUtterance = nil
        return true
    }

    func isCurrentlySpeaking() -> Bool {
        synthesizer.isSpeaking
    }

    func isCurrentlyPaused() -> Bool {
        synthesizer.isPaused
    }

    @objc private func handleAppDidEnterBackground() {
        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            logger.error("Failed to activate audio session in background: \(error.localizedDescription)")
        }
    }

    @objc private func handleAppWillEnterForeground() {
        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            logger.error("Audio session reactivation on foreground failed: \(error.localizedDescription)")
        }
        // Refresh voices in case user downloaded new ones in iOS Settings
        voiceManager.refreshVoices()
        // Recreate synthesizer to pick up new voices
        resetSynthesizer()
    }

    // AVAudioSession does not promise the main thread for this notification.
    @objc nonisolated private func handleAudioInterruption(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }

        if type == .ended {
            MainThread.run { [weak self] in
                self?.resumeAfterInterruption()
            }
        }
    }

    private func resumeAfterInterruption() {
        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            logger.error("Audio session reactivation after interruption failed: \(error.localizedDescription)")
        }
        resetSynthesizer()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }
}
