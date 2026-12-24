import Foundation

struct SpeechQueueItem: Codable, Equatable, Identifiable {
    let id: String
    let title: String
    let content: String?
    let url: String
    // swiftlint:disable:next discouraged_optional_collection
    let labels: [String]?
    let imageUrl: String?
    let language: String
    var lastCharacterIndex = 0
    var totalCharacters = 0
}

extension Bookmark {
    func toSpeechQueueItem() -> SpeechQueueItem {
        let text = title + "\n" + description.stripHTML
        return SpeechQueueItem(
            id: self.id,
            title: title,
            content: description,
            url: url,
            labels: labels,
            imageUrl: resources.image?.src,
            language: (lang ?? "").isEmpty ? "en" : (lang ?? "en"),
            lastCharacterIndex: 0,
            totalCharacters: text.trimmingCharacters(in: .whitespacesAndNewlines).count
        )
    }
}

extension BookmarkDetail {
    func toSpeechQueueItem(_ content: String? = nil) -> SpeechQueueItem {
        let text = content ?? self.content ?? ""
        return SpeechQueueItem(
            id: self.id,
            title: title,
            content: content ?? self.content,
            url: url,
            labels: labels,
            imageUrl: imageUrl,
            language: lang.isEmpty ? "en" : lang,
            lastCharacterIndex: 0,
            totalCharacters: (title + "\n" + text).trimmingCharacters(in: .whitespacesAndNewlines).count
        )
    }
}

@MainActor
@Observable
final class SpeechQueue {
    private let logger = Logger.general
    private var queue: [SpeechQueueItem] = []
    private var isProcessing = false
    /// Set when the item at index 0 has been read to the end but is kept around
    /// for replay. See `dropCompletedItem()`.
    private var didFinishCurrentItem = false
    private let ttsManager: TTSManager
    private let queueKey = "tts_queue"
    private var lastSaveTime: Date = .distantPast

    static let shared = SpeechQueue()

    // Convert ISO 639-1 language codes (e.g., "de", "en") to BCP 47 (e.g., "de-DE", "en-US")
    static func convertToBCP47(_ isoCode: String) -> String {
        // Already a BCP 47 code (e.g. "en-US", "pt-BR")
        if isoCode.contains("-") { return isoCode }

        let mapping: [String: String] = [
            "de": "de-DE",
            "en": "en-US",
            "es": "es-ES",
            "fr": "fr-FR",
            "it": "it-IT",
            "pt": "pt-BR",
            "nl": "nl-NL",
            "ja": "ja-JP",
            "zh": "zh-CN",
            "ko": "ko-KR",
            "ru": "ru-RU",
            "ar": "ar-SA",
            "pl": "pl-PL",
            "sv": "sv-SE",
            "da": "da-DK",
            "nb": "nb-NO",
            "fi": "fi-FI",
            "tr": "tr-TR"
        ]
        return mapping[isoCode.lowercased()] ?? "\(isoCode)-\(isoCode.uppercased())"
    }

    var queueItems: [SpeechQueueItem] = []
    var currentText = ""
    var hasItems = false

    var queueCount: Int {
        queueItems.count
    }

    var currentItem: SpeechQueueItem? {
        queueItems.first
    }

    private init(ttsManager: TTSManager = .shared) {
        self.ttsManager = ttsManager
        loadQueue()
        updatePublishedProperties()

        ttsManager.onUtteranceFinished = { [weak self] in
            self?.onCurrentItemFinished()
        }
        ttsManager.onUtteranceCancelled = { [weak self] in
            self?.onCurrentItemCancelled()
        }
        ttsManager.onPositionUpdate = { [weak self] charIndex in
            self?.updateCurrentPosition(charIndex)
        }
    }

    func enqueue(_ item: SpeechQueueItem) {
        dispatchPrecondition(condition: .onQueue(.main))
        dropCompletedItem()
        queue.append(item)
        updatePublishedProperties()
        saveQueue()
        processQueue()
    }

    func enqueue(contentsOf items: [SpeechQueueItem]) {
        dispatchPrecondition(condition: .onQueue(.main))
        dropCompletedItem()
        queue.append(contentsOf: items)
        updatePublishedProperties()
        saveQueue()
        processQueue()
    }

    /// The article that just finished stays in the queue so the player keeps
    /// showing it and it can be replayed. As soon as something new is queued it
    /// has to go, otherwise `processQueue()` replays it instead of playing the
    /// article the user just added.
    private func dropCompletedItem() {
        guard didFinishCurrentItem, !queue.isEmpty else { return }
        queue.removeFirst()
        didFinishCurrentItem = false
    }

    func stop() {
        dispatchPrecondition(condition: .onQueue(.main))
        logger.debug("SpeechQueue stop() called")
        saveQueue()
        ttsManager.stop()
        isProcessing = false
        updatePublishedProperties()
    }

    func pauseAndSave() {
        ttsManager.pause()
        saveQueue()
    }

    func resumeOrReplay() {
        dispatchPrecondition(condition: .onQueue(.main))
        if ttsManager.isCurrentlyPaused() {
            ttsManager.resume()
        } else if ttsManager.isCurrentlySpeaking() {
            return
        } else if !queue.isEmpty {
            isProcessing = false
            processQueue()
        }
    }

    func clear() {
        dispatchPrecondition(condition: .onQueue(.main))
        logger.debug("SpeechQueue clear() called")
        queue.removeAll()
        didFinishCurrentItem = false
        updatePublishedProperties()
        saveQueue()
        ttsManager.stop()
        isProcessing = false
    }

    private func updatePublishedProperties() {
        queueItems = queue
        currentText = queue.first?.content ?? ""
        hasItems = !queue.isEmpty || ttsManager.isCurrentlySpeaking()
    }

    private func processQueue() {
        guard !isProcessing, !queue.isEmpty else { return }
        isProcessing = true
        didFinishCurrentItem = false
        let next = queue[0]
        updatePublishedProperties()
        saveQueue()
        let textToSpeak = (next.title + "\n" + (next.content ?? "").stripHTML).trimmingCharacters(in: .whitespacesAndNewlines)
        let languageCode = Self.convertToBCP47(next.language)
        ttsManager.speak(
            text: textToSpeak,
            language: languageCode,
            utteranceIndex: 0,
            totalUtterances: queue.count,
            startFromCharacter: next.lastCharacterIndex
        )

        let source = URL(string: next.url)?.host
        ttsManager.updateNowPlaying(title: next.title, source: source, imageUrl: next.imageUrl)
    }

    private func onCurrentItemCancelled() {
        isProcessing = false
        updatePublishedProperties()
    }

    private func onCurrentItemFinished() {
        guard isProcessing else { return }
        isProcessing = false
        if queue.count > 1 {
            queue.removeFirst()
            updatePublishedProperties()
            saveQueue()
            processQueue()
        } else {
            // Last item — keep it visible, reset position for replay
            if !queue.isEmpty {
                queue[0].lastCharacterIndex = 0
                didFinishCurrentItem = true
            }
            updatePublishedProperties()
            saveQueue()
        }
    }

    // MARK: - Queue Management

    func insertAfterCurrent(_ item: SpeechQueueItem) {
        dispatchPrecondition(condition: .onQueue(.main))
        dropCompletedItem()
        if queue.isEmpty {
            enqueue(item)
        } else {
            queue.insert(item, at: 1)
            updatePublishedProperties()
            saveQueue()
            if !isProcessing {
                processQueue()
            }
        }
    }

    func move(from source: IndexSet, to destination: Int) {
        // Don't allow moving the currently playing item (index 0)
        let adjustedSource = source.filter { $0 > 0 }
        guard !adjustedSource.isEmpty else { return }
        let adjustedDestination = max(1, destination)
        queue.move(fromOffsets: IndexSet(adjustedSource), toOffset: adjustedDestination)
        updatePublishedProperties()
        saveQueue()
    }

    func remove(at offsets: IndexSet) {
        let removingCurrent = offsets.contains(0)
        queue.remove(atOffsets: offsets)
        updatePublishedProperties()
        saveQueue()
        if removingCurrent {
            ttsManager.stop()
            isProcessing = false
            didFinishCurrentItem = false
            processQueue()
        }
    }

    func skipTo(index: Int) {
        guard index > 0, index < queue.count else { return }
        let item = queue.remove(at: index)
        queue.insert(item, at: 0)
        ttsManager.stop()
        isProcessing = false
        didFinishCurrentItem = false
        updatePublishedProperties()
        saveQueue()
        processQueue()
    }

    func skipToNext() {
        guard !queue.isEmpty else { return }
        ttsManager.stop()
        queue.removeFirst()
        isProcessing = false
        didFinishCurrentItem = false
        updatePublishedProperties()
        saveQueue()
        processQueue()
    }

    func seekBack(seconds: Double = 30) {
        ttsManager.seekBack(seconds: seconds)
    }

    func seekForward(seconds: Double = 30) {
        ttsManager.seekForward(seconds: seconds)
    }

    func seekToPosition(_ percentage: Double) {
        guard let current = queue.first else { return }
        let totalChars = current.totalCharacters
        let targetChar = Int(percentage * Double(totalChars))
        ttsManager.seek(toCharacter: targetChar)
    }

    // MARK: - Position Tracking

    func updateCurrentPosition(_ characterIndex: Int) {
        guard !queue.isEmpty else { return }
        // Not copied to queueItems: this runs with every spoken word, and rebuilding the
        // player that often makes its buttons miss taps.
        queue[0].lastCharacterIndex = characterIndex

        // Save every 5 seconds
        let now = Date()
        if now.timeIntervalSince(lastSaveTime) >= 5.0 {
            lastSaveTime = now
            saveQueue()
        }
    }

    func savePositionNow() {
        saveQueue()
    }

    // MARK: - Persistenz
    private func saveQueue() {
        let defaults = UserDefaults.standard
        do {
            let data = try JSONEncoder().encode(queue)
            logger.debug("SpeechQueue saving queue (\(queue.count) items)")
            defaults.set(data, forKey: queueKey)
        } catch {
            logger.error("SpeechQueue failed to save queue: \(error.localizedDescription)")
        }
    }

    private func loadQueue() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: queueKey) {
            do {
                let savedQueue = try JSONDecoder().decode([SpeechQueueItem].self, from: data)
                queue = savedQueue
                logger.debug("SpeechQueue loaded queue (\(queue.count) items)")
            } catch {
                logger.error("SpeechQueue failed to load queue: \(error.localizedDescription)")
                defaults.removeObject(forKey: queueKey)
                queue = []
            }
        }
        if queue.isEmpty {
            logger.debug("SpeechQueue is empty after loading")
        }
    }
}
