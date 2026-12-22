import Foundation
import AVFoundation
import MediaPlayer
import Combine

/// 单本书的阅读 + 朗读状态机。
///
/// 设计要点：
/// - 文本按 UTF-16 偏移记录进度，句子/页都以偏移为边界；
/// - 一次只排队“当前句 + 下一句”，避免一次塞入整章造成阻塞；
/// - 暂停用 AVSpeechSynthesizer 自带队列（可无损续播）；改语速/音色或跳页时重建队列；
/// - 章节读完后自动进入下一章；整本读完标记 finished；
/// - 音频会话使用 .playback + spokenAudio，请配合 Info.plist 的 UIBackgroundModes=audio。
@MainActor
final class ReaderModel: NSObject, ObservableObject {
    private let initialBook: Book
    private let store: BookStore
    private var synthesizer = AVSpeechSynthesizer()
    private let kokoroPlayback = KokoroPlaybackController()
    private var activeEngine: PlaybackEngine = .system
    private var forceSystemForSession = false

    private enum PlaybackEngine {
        case system
        case kokoro
    }

    // MARK: 对外发布的状态

    @Published private(set) var chapters: [Chapter] = []
    @Published private(set) var sentences: [NSRange] = []
    @Published private(set) var pages: [PageInfo] = []
    @Published private(set) var currentChapterIndex = 0
    @Published private(set) var currentSentenceIndex = 0
    @Published private(set) var currentPageIndex = 0
    @Published private(set) var isReady = false
    @Published private(set) var isLoading = false
    @Published private(set) var loadError: String?
    @Published private(set) var isPlaying = false
    @Published private(set) var isPaused = false
    @Published private(set) var finished = false
    @Published private(set) var speed: Double = 1.0
    @Published private(set) var selectedVoiceID: String?
    @Published var audioWarning: String?

    // MARK: 内部状态

    private var text: NSString?
    private var textLength = 0
    /// 当前朗读位置，允许落在句子中间（由 willSpeakRange 回调更新）
    private var currentSpokenOffset = 0

    private var utteranceSentenceIndex: [ObjectIdentifier: Int] = [:]
    private var enqueuedSentenceIndices: Set<Int> = []
    private var pausedQueueValid = false
    private var wasInterruptedWhilePlaying = false
    private var observerTokens: [NSObjectProtocol] = []
    private var remoteCommandTargets: [(command: MPRemoteCommand, token: Any)] = []
    private var isShutDown = false
    private var prewarmTask: Task<Void, Never>?
    private var lastProgressPersistUptime: TimeInterval = 0
    private let progressPersistInterval: TimeInterval = 2.0
    private var playbackWatchdogTimer: Timer?
    private var foregroundCheckTask: Task<Void, Never>?
    private var transientWarningTask: Task<Void, Never>?
    private var isAppInBackground = false
    private var lastPlaybackProgressUptime: TimeInterval = 0
    private var lastAutoResumeUptime: TimeInterval = 0
    private var autoResumeCount = 0

    private enum DefaultsKey {
        static let speed = "tts.speed"
        static let voice = "tts.voice"
    }

    // MARK: 初始化

    init(book: Book, store: BookStore) {
        self.initialBook = book
        self.store = store

        let defaults = UserDefaults.standard
        let savedSpeed = defaults.object(forKey: DefaultsKey.speed) as? Double ?? 1.0
        self.speed = min(1.8, max(0.5, savedSpeed))
        self.selectedVoiceID = defaults.string(forKey: DefaultsKey.voice)
        self.finished = book.finished

        super.init()

        synthesizer.delegate = self
        setupKokoroCallbacks()
        setupAudioObservers()
        setupRemoteCommands()
    }

    private func setupKokoroCallbacks() {
        kokoroPlayback.onSentenceStarted = { [weak self] index in
            self?.handleKokoroSentenceStarted(index)
        }
        kokoroPlayback.onFinished = { [weak self] in
            self?.handleKokoroFinished()
        }
        kokoroPlayback.onError = { [weak self] error, sentenceIndex in
            self?.handleKokoroError(error, sentenceIndex: sentenceIndex)
        }
        kokoroPlayback.onSentenceSkipped = { [weak self] index, error in
            self?.handleKokoroSkipped(index, error: error)
        }
        kokoroPlayback.onPlaybackProgress = { [weak self] in
            self?.markPlaybackProgress()
        }
    }

    // MARK: 加载

    func load() async {
        guard !isLoading, !isReady, !isShutDown else { return }
        isLoading = true
        loadError = nil

        let fileURL = store.booksDirectory.appendingPathComponent(initialBook.fileName)
        let initialChapters = initialBook.chapters

        do {
            let result = try await Task.detached(priority: .userInitiated) { () throws -> (text: String, encodingName: String, chapters: [Chapter], length: Int) in
                let data = try Data(contentsOf: fileURL)
                guard !data.isEmpty else { throw TextCodecError.emptyFile }
                let decoded = try TextCodec.decode(data: data)
                let nsText = decoded.text as NSString
                let length = nsText.length
                var chapters = initialChapters
                let invalid = chapters.isEmpty || chapters.contains { $0.start < 0 || $0.end > length || $0.start > $0.end }
                if invalid {
                    chapters = NovelParser.parseChapters(text: decoded.text)
                }
                return (decoded.text, decoded.encodingName, chapters, length)
            }.value

            isLoading = false
            guard !isShutDown else { return }

            text = result.text as NSString
            textLength = result.length
            chapters = result.chapters
            finished = initialBook.finished

            store.updateMetadata(
                bookID: initialBook.id,
                chapters: result.chapters,
                charCount: result.length,
                encodingName: result.encodingName
            )

            let rawOffset = result.length > 0 ? min(max(initialBook.lastOffset, 0), result.length - 1) : 0
            let chapterIndex = NovelParser.chapterIndex(for: rawOffset, in: result.chapters)
            loadChapter(chapterIndex, targetOffset: rawOffset)
            store.markOpened(bookID: initialBook.id)
            isReady = true
            updateNowPlaying()
            prewarmCurrentSentence()
        } catch {
            isLoading = false
            if !isShutDown {
                loadError = "无法打开这本书：\(error.localizedDescription)"
            }
        }
    }

    private func loadChapter(_ index: Int, targetOffset: Int?) {
        guard let text = text, chapters.indices.contains(index) else { return }
        let chapter = chapters[index]
        currentChapterIndex = index

        let range = NSRange(location: chapter.start, length: max(0, chapter.end - chapter.start))
        let chapterSentences = NovelParser.sentences(in: text, range: range)
        sentences = chapterSentences
        pages = NovelParser.pages(for: chapterSentences)

        let target = targetOffset ?? chapter.start
        let sentenceIndex = NovelParser.sentenceIndex(for: target, in: chapterSentences) ?? 0
        currentSentenceIndex = sentenceIndex
        currentPageIndex = NovelParser.pageIndex(forSentence: sentenceIndex, in: pages) ?? 0
        if chapterSentences.indices.contains(sentenceIndex) {
            currentSpokenOffset = chapterSentences[sentenceIndex].location
        } else {
            currentSpokenOffset = target
        }
    }

    // MARK: 播放控制

    func togglePlayPause() {
        if isPlaying {
            pauseByUser()
        } else if isPaused {
            resumeFromPause()
        } else {
            startFromCurrent()
        }
    }

    private func startFromCurrent() {
        guard let text = text, isReady, !isShutDown else { return }

        if finished {
            finished = false
            loadChapter(0, targetOffset: 0)
            store.updateProgress(bookID: initialBook.id, offset: 0, chapterIndex: 0, finished: false)
        }

        guard !sentences.isEmpty else {
            finishBook()
            return
        }

        activateAudioSession()
        cancelSpeech()
        isPlaying = true
        isPaused = false
        pausedQueueValid = false
        wasInterruptedWhilePlaying = false
        markPlaybackProgress()
        if sentences.indices.contains(currentSentenceIndex) {
            currentSpokenOffset = sentences[currentSentenceIndex].location
        }

        let voice = resolvedSpeechVoice()
        if let voice,
           voice.engine == .kokoro,
           !forceSystemForSession,
           let speakerID = voice.speakerID,
           kokoroAvailable {
            activeEngine = .kokoro
            let texts = sentences.map { text.substring(with: $0) }
            kokoroPlayback.start(
                texts: texts,
                from: currentSentenceIndex,
                speakerID: speakerID,
                speed: speed
            )
        } else {
            activeEngine = .system
            if selectedVoiceID?.hasPrefix("kokoro:") == true, !kokoroAvailable {
                audioWarning = "未找到内置 Kokoro 模型资源，已使用系统语音朗读。"
            }
            enqueueSentence(at: currentSentenceIndex)
        }
        persistCurrentPosition()
        updateNowPlaying()
    }

    /// 在用户还没点播放时，提前合成当前句并放进引擎缓存。
    /// 这样第一次点“朗读”时不需要等待模型初始化和第一句合成。
    private func prewarmCurrentSentence() {
        guard isReady, !isShutDown, !isPlaying,
              kokoroAvailable,
              sentences.indices.contains(currentSentenceIndex),
              let text = text,
              let voice = resolvedSpeechVoice(),
              voice.engine == .kokoro,
              let speakerID = voice.speakerID else { return }
        let sentence = text.substring(with: sentences[currentSentenceIndex])
        let currentSpeed = speed
        prewarmTask?.cancel()
        prewarmTask = Task(priority: .utility) {
            await KokoroSpeechEngine.shared.prewarm(
                text: sentence,
                speakerID: speakerID,
                speed: currentSpeed
            )
        }
    }

    private func pauseByUser() {
        guard isPlaying else { return }
        wasInterruptedWhilePlaying = false
        if activeEngine == .kokoro, kokoroPlayback.isActive {
            kokoroPlayback.pause()
            pausedQueueValid = false
        } else {
            let paused = synthesizer.pauseSpeaking(at: .immediate)
            pausedQueueValid = paused || synthesizer.isPaused
        }
        isPlaying = false
        isPaused = true
        persistCurrentPosition()
        updateNowPlaying()
    }

    private func resumeFromPause() {
        guard isPaused else { return }
        if activeEngine == .kokoro, kokoroPlayback.isActive {
            kokoroPlayback.resume()
            isPlaying = true
            isPaused = false
            pausedQueueValid = false
            markPlaybackProgress()
            updateNowPlaying()
            return
        }
        if pausedQueueValid, synthesizer.continueSpeaking() {
            isPlaying = true
            isPaused = false
            pausedQueueValid = false
            markPlaybackProgress()
            updateNowPlaying()
            return
        }
        pausedQueueValid = false
        startFromCurrent()
    }

    private func applySpeechSettingsChange() {
        guard let _ = text, isReady else { return }
        let wasPlaying = isPlaying
        let wasPaused = isPaused
        cancelSpeech()
        if wasPlaying {
            startFromCurrent()
        } else if wasPaused {
            isPlaying = false
            isPaused = true
            pausedQueueValid = false
            persistCurrentPosition()
            updateNowPlaying()
            prewarmCurrentSentence()
        } else {
            prewarmCurrentSentence()
        }
    }

    private func cancelSpeech() {
        utteranceSentenceIndex.removeAll()
        enqueuedSentenceIndices.removeAll()
        pausedQueueValid = false
        kokoroPlayback.stop()
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }

    private func finishBook() {
        isPlaying = false
        isPaused = false
        pausedQueueValid = false
        finished = true
        cancelSpeech()
        store.updateProgress(
            bookID: initialBook.id,
            offset: currentSpokenOffset,
            chapterIndex: currentChapterIndex,
            finished: true
        )
        updateNowPlaying()
    }

    /// 保存当前进度并立刻写盘（进入后台 / 页面退出 / 锁屏时调用）。
    func persistNow() {
        if isReady {
            persistCurrentPosition()
        }
        store.flush()
    }

    private func persistCurrentPosition(force: Bool = true) {
        guard isReady else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if !force, now - lastProgressPersistUptime < progressPersistInterval {
            return
        }
        lastProgressPersistUptime = now
        let offset = max(0, min(currentSpokenOffset, textLength))
        store.updateProgress(
            bookID: initialBook.id,
            offset: offset,
            chapterIndex: currentChapterIndex,
            finished: finished
        )
    }

    func shutdown() {
        guard !isShutDown else { return }
        isShutDown = true
        if isReady {
            persistCurrentPosition()
        }
        cancelSpeech()
        prewarmTask?.cancel()
        prewarmTask = nil
        foregroundCheckTask?.cancel()
        foregroundCheckTask = nil
        transientWarningTask?.cancel()
        transientWarningTask = nil
        isPlaying = false
        isPaused = false
        pausedQueueValid = false
        removeAudioObservers()
        removeRemoteCommands()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        store.flush()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: 队列

    private func enqueueSentence(at index: Int) {
        guard let text = text,
              sentences.indices.contains(index),
              !enqueuedSentenceIndices.contains(index) else { return }

        let utterance = AVSpeechUtterance(string: text.substring(with: sentences[index]))
        utterance.voice = resolvedSystemVoice()
        utterance.rate = Float(min(max(speed * Double(AVSpeechUtteranceDefaultSpeechRate), 0.05), 1.0))
        utterance.volume = 1.0
        utterance.pitchMultiplier = 1.0
        utterance.preUtteranceDelay = 0
        utterance.postUtteranceDelay = 0

        utteranceSentenceIndex[ObjectIdentifier(utterance)] = index
        enqueuedSentenceIndices.insert(index)
        synthesizer.speak(utterance)
    }

    private func handleDidStart(_ id: ObjectIdentifier) {
        guard let index = utteranceSentenceIndex[id], sentences.indices.contains(index) else { return }
        currentSentenceIndex = index
        if let page = NovelParser.pageIndex(forSentence: index, in: pages) {
            currentPageIndex = page
        }
        currentSpokenOffset = sentences[index].location
        finished = false
        markPlaybackProgress()
        persistCurrentPosition(force: false)

        if index + 1 < sentences.count {
            enqueueSentence(at: index + 1)
        }
    }

    private func handleDidFinish(_ id: ObjectIdentifier) {
        guard let index = utteranceSentenceIndex.removeValue(forKey: id) else { return }
        enqueuedSentenceIndices.remove(index)
        guard isPlaying else { return }
        if index == sentences.count - 1 {
            advanceToNextChapter()
        }
    }

    private func handleDidCancel(_ id: ObjectIdentifier) {
        guard let index = utteranceSentenceIndex.removeValue(forKey: id) else { return }
        enqueuedSentenceIndices.remove(index)
    }

    private func handleWillSpeak(_ id: ObjectIdentifier, range: NSRange) {
        guard let index = utteranceSentenceIndex[id],
              index == currentSentenceIndex,
              sentences.indices.contains(index) else { return }
        let sentence = sentences[index]
        let offset = sentence.location + min(max(range.location, 0), sentence.length)
        currentSpokenOffset = min(offset, sentence.location + sentence.length)
        markPlaybackProgress()
    }

    private func handleKokoroSentenceStarted(_ index: Int) {
        guard isPlaying, activeEngine == .kokoro, sentences.indices.contains(index) else { return }
        currentSentenceIndex = index
        if let page = NovelParser.pageIndex(forSentence: index, in: pages) {
            currentPageIndex = page
        }
        currentSpokenOffset = sentences[index].location
        finished = false
        markPlaybackProgress()
        persistCurrentPosition(force: false)
    }

    private func handleKokoroFinished() {
        guard isPlaying, activeEngine == .kokoro else { return }
        advanceToNextChapter()
    }

    private func handleKokoroSkipped(_ index: Int, error: Error) {
        guard isPlaying, activeEngine == .kokoro, !isShutDown else { return }
        PlaybackLog.log("reader.skipNotice index=\(index) error=\(error.localizedDescription)")
        showTransientWarning("已跳过第 \(index + 1) 句（本地语音生成失败），继续朗读下一句。")
    }

    private func showTransientWarning(_ message: String) {
        transientWarningTask?.cancel()
        audioWarning = message
        transientWarningTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled, let self else { return }
            if self.audioWarning == message {
                self.audioWarning = nil
            }
        }
    }

    private func handleKokoroError(_ error: Error, sentenceIndex: Int) {
        guard isPlaying, activeEngine == .kokoro, !isShutDown else { return }
        let fallbackIndex = sentences.indices.contains(sentenceIndex) ? sentenceIndex : currentSentenceIndex
        let prefix: String
        if let playbackError = error as? KokoroPlaybackController.PlaybackError {
            switch playbackError {
            case .consecutiveFailures, .retryFailedAfterPause:
                prefix = "本地 Kokoro 连续合成失败，已切换为系统语音"
            case .playbackFailed:
                prefix = "本地 Kokoro 播放失败，已切换为系统语音"
            }
        } else {
            prefix = "本地 Kokoro 合成失败，已切换为系统语音"
        }
        transientWarningTask?.cancel()
        audioWarning = "\(prefix)：\(error.localizedDescription)"
        forceSystemForSession = true
        activeEngine = .system
        cancelSpeech()
        if sentences.indices.contains(fallbackIndex) {
            currentSentenceIndex = fallbackIndex
            if let page = NovelParser.pageIndex(forSentence: fallbackIndex, in: pages) {
                currentPageIndex = page
            }
            currentSpokenOffset = sentences[fallbackIndex].location
            markPlaybackProgress()
            persistCurrentPosition(force: false)
            enqueueSentence(at: fallbackIndex)
        } else {
            finishBook()
        }
        updateNowPlaying()
    }

    private func advanceToNextChapter() {
        var next = currentChapterIndex + 1
        while chapters.indices.contains(next) {
            utteranceSentenceIndex.removeAll()
            enqueuedSentenceIndices.removeAll()
            loadChapter(next, targetOffset: nil)
            if !sentences.isEmpty {
                if isPlaying {
                    startFromCurrent()
                }
                return
            }
            next += 1
        }
        finishBook()
    }

    // MARK: 页面与章节跳转

    func goToNextPage() {
        guard currentPageIndex + 1 < pages.count else { return }
        seek(toSentence: pages[currentPageIndex + 1].sentenceRange.lowerBound)
    }

    func goToPreviousPage() {
        guard currentPageIndex > 0 else { return }
        seek(toSentence: pages[currentPageIndex - 1].sentenceRange.lowerBound)
    }

    private func seek(toSentence sentenceIndex: Int) {
        guard sentences.indices.contains(sentenceIndex) else { return }
        let wasPlaying = isPlaying
        let wasPaused = isPaused

        if finished {
            finished = false
            store.updateProgress(
                bookID: initialBook.id,
                offset: sentences[sentenceIndex].location,
                chapterIndex: currentChapterIndex,
                finished: false
            )
        }

        cancelSpeech()
        currentSentenceIndex = sentenceIndex
        currentPageIndex = NovelParser.pageIndex(forSentence: sentenceIndex, in: pages) ?? currentPageIndex
        currentSpokenOffset = sentences[sentenceIndex].location

        if wasPlaying {
            startFromCurrent()
        } else {
            pausedQueueValid = false
            if wasPaused { isPaused = true }
            persistCurrentPosition()
            updateNowPlaying()
            prewarmCurrentSentence()
        }
    }

    func goToChapter(_ index: Int) {
        guard chapters.indices.contains(index), index != currentChapterIndex else { return }
        let wasPlaying = isPlaying
        let wasPaused = isPaused

        cancelSpeech()
        finished = false
        loadChapter(index, targetOffset: nil)

        if wasPlaying {
            startFromCurrent()
        } else {
            pausedQueueValid = false
            if wasPaused { isPaused = true }
            persistCurrentPosition()
            updateNowPlaying()
            prewarmCurrentSentence()
        }
    }

    func goToPreviousChapter() {
        guard currentChapterIndex > 0 else { return }
        goToChapter(currentChapterIndex - 1)
    }

    func goToNextChapter() {
        guard currentChapterIndex + 1 < chapters.count else { return }
        goToChapter(currentChapterIndex + 1)
    }

    // MARK: 语速 / 音色

    func setSpeed(_ newValue: Double) {
        let clamped = min(1.8, max(0.5, newValue))
        let rounded = (clamped * 100).rounded() / 100
        guard abs(rounded - speed) > 0.0001 else { return }
        speed = rounded
        UserDefaults.standard.set(rounded, forKey: DefaultsKey.speed)
        applySpeechSettingsChange()
    }

    func selectVoice(_ voice: SpeechVoice) {
        if voice.engine == .kokoro {
            guard kokoroAvailable, voice.speakerID != nil else { return }
        } else {
            guard voice.systemVoiceIdentifier != nil else { return }
        }
        guard voice.id != resolvedSpeechVoice()?.id else { return }
        selectedVoiceID = voice.id
        UserDefaults.standard.set(voice.id, forKey: DefaultsKey.voice)
        forceSystemForSession = false
        applySpeechSettingsChange()
    }

    private lazy var kokoroAvailable = KokoroResources.isAvailable()

    private lazy var chineseAVVoices: [AVSpeechSynthesisVoice] = {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.lowercased().hasPrefix("zh") }
            .sorted { lhs, rhs in
                let leftLanguage = languageRank(lhs.language)
                let rightLanguage = languageRank(rhs.language)
                if leftLanguage != rightLanguage { return leftLanguage < rightLanguage }
                let leftQuality = voiceRank(lhs)
                let rightQuality = voiceRank(rhs)
                if leftQuality != rightQuality { return leftQuality > rightQuality }
                return lhs.name.localizedCompare(rhs.name) == .orderedAscending
            }
    }()

    private lazy var systemVoiceCache: [SpeechVoice] = {
        chineseAVVoices.map { SpeechVoice.system($0, subtitle: systemVoiceSubtitle($0)) }
    }()

    var kokoroVoices: [SpeechVoice] {
        kokoroAvailable ? SpeechVoice.kokoroVoices : []
    }

    var systemVoices: [SpeechVoice] {
        systemVoiceCache
    }

    var availableVoices: [SpeechVoice] {
        kokoroVoices + systemVoices
    }

    /// 当前实际生效的音色（包含默认回退），供设置页一次性读取。
    var activeVoiceID: String? {
        resolvedSpeechVoice()?.id
    }

    func isVoiceSelected(_ voice: SpeechVoice) -> Bool {
        resolvedSpeechVoice()?.id == voice.id
    }

    func voiceSubtitle(_ voice: SpeechVoice) -> String {
        voice.subtitle
    }

    private func systemVoiceSubtitle(_ voice: AVSpeechSynthesisVoice) -> String {
        let lower = voice.language.lowercased()
        let languageName: String
        if lower.hasPrefix("zh-cn") {
            languageName = "普通话"
        } else if lower.hasPrefix("zh-tw") {
            languageName = "台湾国语"
        } else if lower.hasPrefix("zh-hk") {
            languageName = "粤语"
        } else {
            languageName = voice.language
        }

        let qualityName: String
        switch voice.quality {
        case .premium:
            qualityName = "超高品质"
        case .enhanced:
            qualityName = "增强"
        default:
            qualityName = "标准"
        }
        return "\(languageName)（\(voice.language)）· \(qualityName)"
    }

    private func resolvedSpeechVoice() -> SpeechVoice? {
        let systems = systemVoices
        if let id = selectedVoiceID, let voice = systems.first(where: { $0.id == id }) {
            return voice
        }
        if !forceSystemForSession, kokoroAvailable {
            if let id = selectedVoiceID, id.hasPrefix("kokoro:"),
               let voice = SpeechVoice.kokoroVoices.first(where: { $0.id == id }) {
                return voice
            }
            if let voice = SpeechVoice.kokoroVoices.first(where: { $0.speakerID == 47 }) {
                return voice
            }
        }
        return systems.first
    }

    private func resolvedSystemVoice() -> AVSpeechSynthesisVoice? {
        if let id = selectedVoiceID, !id.hasPrefix("kokoro:"),
           let voice = AVSpeechSynthesisVoice(identifier: id),
           voice.language.lowercased().hasPrefix("zh") {
            return voice
        }
        let chineseVoices = chineseAVVoices
        let mandarin = chineseVoices.filter { $0.language.lowercased().hasPrefix("zh-cn") }
        if let voice = mandarin.max(by: { voiceRank($0) < voiceRank($1) }) {
            return voice
        }
        if let voice = chineseVoices.max(by: { voiceRank($0) < voiceRank($1) }) {
            return voice
        }
        return AVSpeechSynthesisVoice(language: "zh-CN")
    }

    private func voiceRank(_ voice: AVSpeechSynthesisVoice) -> Int {
        switch voice.quality {
        case .premium:
            return 2
        case .enhanced:
            return 1
        default:
            return 0
        }
    }

    private func languageRank(_ language: String) -> Int {
        let lower = language.lowercased()
        if lower.hasPrefix("zh-cn") { return 0 }
        if lower.hasPrefix("zh-tw") { return 1 }
        if lower.hasPrefix("zh-hk") { return 2 }
        return 3
    }

    // MARK: 音频会话 / 打断

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try session.setActive(true)
            audioWarning = nil
        } catch {
            audioWarning = "音频会话配置失败：\(error.localizedDescription)"
        }
    }

    // MARK: App 生命周期 / 播放看护

    func handleAppDidEnterBackground() {
        guard !isShutDown else { return }
        isAppInBackground = true
        PlaybackLog.log("app.didEnterBackground playing=\(isPlaying) paused=\(isPaused) sentence=\(currentSentenceIndex)")
        if isReady {
            persistNow()
        }
    }

    func handleAppDidBecomeActive() {
        guard !isShutDown else { return }
        isAppInBackground = false
        PlaybackLog.log("app.didBecomeActive playing=\(isPlaying) paused=\(isPaused) sentence=\(currentSentenceIndex) autoResumeCount=\(autoResumeCount)")
        if isReady {
            persistNow()
        }
        foregroundCheckTask?.cancel()
        guard isPlaying, !isPaused else { return }
        // 给刚回前台的正常进度回调一点时间，避免把仍在后台播放的句子误判成卡死。
        foregroundCheckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled, let self else { return }
            self.checkPlaybackStallIfNeeded(reason: "foreground")
        }
    }

    private func markPlaybackProgress() {
        lastPlaybackProgressUptime = ProcessInfo.processInfo.systemUptime
    }

    private func setupPlaybackWatchdog() {
        playbackWatchdogTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkPlaybackStallIfNeeded()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        playbackWatchdogTimer = timer
    }

    private func checkPlaybackStallIfNeeded(reason: String = "timer") {
        guard !isShutDown, isReady, isPlaying, !isPaused, !isAppInBackground else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let idle = now - lastPlaybackProgressUptime
        guard idle >= 5.0 else { return }
        guard now - lastAutoResumeUptime >= 6.0 else { return }
        lastAutoResumeUptime = now
        autoResumeCount += 1
        PlaybackLog.log("watchdog.autoResume count=\(autoResumeCount) idleMs=\(Int((idle * 1000).rounded())) sentence=\(currentSentenceIndex) engine=\(activeEngine == .kokoro ? "kokoro" : "system") trigger=\(reason)")
        startFromCurrent()
    }

    private func handleMediaServicesReset() {
        guard !isShutDown else { return }
        let wasPlaying = isPlaying
        let wasPaused = isPaused
        PlaybackLog.log("media.reset playing=\(wasPlaying) paused=\(wasPaused) sentence=\(currentSentenceIndex) engine=\(activeEngine == .kokoro ? "kokoro" : "system")")

        kokoroPlayback.stop()
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
        synthesizer.delegate = nil
        synthesizer = AVSpeechSynthesizer()
        synthesizer.delegate = self
        utteranceSentenceIndex.removeAll()
        enqueuedSentenceIndices.removeAll()
        pausedQueueValid = false

        activateAudioSession()

        if wasPlaying {
            autoResumeCount += 1
            PlaybackLog.log("media.reset.autoResume count=\(autoResumeCount)")
            isPlaying = false
            isPaused = false
            startFromCurrent()
        } else if wasPaused {
            isPlaying = false
            isPaused = true
            updateNowPlaying()
        } else {
            updateNowPlaying()
        }
    }

    private func setupAudioObservers() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()

        observerTokens.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: session,
            queue: .main
        ) { [weak self] notification in
            let userInfo = notification.userInfo
            Task { @MainActor [weak self] in
                self?.handleInterruption(userInfo: userInfo)
            }
        })

        observerTokens.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: session,
            queue: .main
        ) { [weak self] notification in
            let userInfo = notification.userInfo
            Task { @MainActor [weak self] in
                self?.handleRouteChange(userInfo: userInfo)
            }
        })

        observerTokens.append(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleMediaServicesReset()
            }
        })

        setupPlaybackWatchdog()
    }

    private func removeAudioObservers() {
        let center = NotificationCenter.default
        observerTokens.forEach { center.removeObserver($0) }
        observerTokens.removeAll()
        playbackWatchdogTimer?.invalidate()
        playbackWatchdogTimer = nil
        foregroundCheckTask?.cancel()
        foregroundCheckTask = nil
    }

    private func handleInterruption(userInfo: [AnyHashable: Any]?) {
        guard let rawType = (userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue,
              let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }

        switch type {
        case .began:
            guard isPlaying else { return }
            wasInterruptedWhilePlaying = true
            if activeEngine == .kokoro, kokoroPlayback.isActive {
                kokoroPlayback.pause()
                pausedQueueValid = false
            } else {
                let paused = synthesizer.pauseSpeaking(at: .immediate)
                pausedQueueValid = paused || synthesizer.isPaused
            }
            isPlaying = false
            isPaused = true
            persistCurrentPosition()
            updateNowPlaying()

        case .ended:
            guard wasInterruptedWhilePlaying else { return }
            wasInterruptedWhilePlaying = false
            guard isPaused else { return }

            let rawOptions = (userInfo?[AVAudioSessionInterruptionOptionKey] as? NSNumber)?.uintValue ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
            // 正常情况下系统会带 shouldResume；另外如果此时没有别的 App 在放音频，也允许自动恢复，
            // 避免某些系统的来电结束后漏掉自动续播。
            let canResume = options.contains(.shouldResume) || !AVAudioSession.sharedInstance().isOtherAudioPlaying
            if canResume {
                do {
                    try AVAudioSession.sharedInstance().setActive(true)
                    resumeFromPause()
                } catch {
                    audioWarning = "通话结束后恢复音频会话失败：\(error.localizedDescription)"
                    PlaybackLog.log("interruption.setActiveFailed error=\(error.localizedDescription)")
                }
            }

        @unknown default:
            break
        }
    }

    private func handleRouteChange(userInfo: [AnyHashable: Any]?) {
        guard let rawReason = (userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue,
              let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else { return }
        // 拔出耳机时暂停，避免突然外放
        if reason == .oldDeviceUnavailable, isPlaying {
            pauseByUser()
        }
    }

    // MARK: 锁屏控制

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true

        let playToken = center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.isPaused {
                    self.resumeFromPause()
                } else if !self.isPlaying {
                    self.startFromCurrent()
                }
            }
            return .success
        }
        remoteCommandTargets.append((center.playCommand, playToken))

        let pauseToken = center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pauseByUser()
            }
            return .success
        }
        remoteCommandTargets.append((center.pauseCommand, pauseToken))

        let toggleToken = center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.togglePlayPause()
            }
            return .success
        }
        remoteCommandTargets.append((center.togglePlayPauseCommand, toggleToken))

        let nextToken = center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.goToNextChapter()
            }
            return .success
        }
        remoteCommandTargets.append((center.nextTrackCommand, nextToken))

        let previousToken = center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.goToPreviousChapter()
            }
            return .success
        }
        remoteCommandTargets.append((center.previousTrackCommand, previousToken))
    }

    private func removeRemoteCommands() {
        for target in remoteCommandTargets {
            target.command.removeTarget(target.token)
        }
        remoteCommandTargets.removeAll()
    }

    private func updateNowPlaying() {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: initialBook.title,
            MPMediaItemPropertyArtist: currentChapterTitle,
            MPMediaItemPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0
        ]
        if currentChapterTitle.isEmpty {
            info[MPMediaItemPropertyArtist] = initialBook.title
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info

        if isPlaying {
            MPNowPlayingInfoCenter.default().playbackState = .playing
        } else if isPaused || finished {
            MPNowPlayingInfoCenter.default().playbackState = .paused
        } else {
            MPNowPlayingInfoCenter.default().playbackState = .stopped
        }
    }

    // MARK: 只读派生状态

    var currentChapterTitle: String {
        if chapters.indices.contains(currentChapterIndex) {
            return chapters[currentChapterIndex].title
        }
        return initialBook.title
    }

    var pageText: String {
        guard let text = text, pages.indices.contains(currentPageIndex) else { return "" }
        return text.substring(with: pages[currentPageIndex].charRange)
    }

    /// 当前高亮句子在当前页文本内的范围（UTF-16）。
    var highlightLocalRange: NSRange? {
        guard pages.indices.contains(currentPageIndex),
              sentences.indices.contains(currentSentenceIndex) else { return nil }
        let page = pages[currentPageIndex]
        let sentence = sentences[currentSentenceIndex]
        let pageEnd = page.charRange.location + page.charRange.length
        let start = max(sentence.location, page.charRange.location)
        let end = min(sentence.location + sentence.length, pageEnd)
        guard end > start else { return nil }
        return NSRange(location: start - page.charRange.location, length: end - start)
    }

    var progress: Double {
        if finished { return 1 }
        guard textLength > 0 else { return 0 }
        let offset = sentences.indices.contains(currentSentenceIndex)
            ? sentences[currentSentenceIndex].location
            : currentSpokenOffset
        return min(1, max(0, Double(offset) / Double(textLength)))
    }

    var pageCount: Int { pages.count }
    var canGoNextPage: Bool { currentPageIndex + 1 < pages.count }
    var canGoPreviousPage: Bool { currentPageIndex > 0 }
    var canGoNextChapter: Bool { currentChapterIndex + 1 < chapters.count }
    var canGoPreviousChapter: Bool { currentChapterIndex > 0 }
    var canPlay: Bool { isReady && !sentences.isEmpty }
    var pageLabel: String { pages.isEmpty ? "—" : "第 \(currentPageIndex + 1) / \(pages.count) 页" }
    var progressPercentText: String { "\(Int((progress * 100).rounded()))%" }
}

// MARK: - AVSpeechSynthesizerDelegate

extension ReaderModel: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            self?.handleDidStart(id)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            self?.handleDidFinish(id)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            self?.handleDidCancel(id)
        }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        willSpeakRangeOfSpeechString characterRange: NSRange,
        utterance: AVSpeechUtterance
    ) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            self?.handleWillSpeak(id, range: characterRange)
        }
    }
}
