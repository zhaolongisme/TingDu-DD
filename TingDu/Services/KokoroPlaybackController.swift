import Foundation
import AVFoundation
import UIKit

/// 把一章拆成逐句的 Kokoro 音频，用 AVAudioPlayer 顺序播放。
/// 一个 producer 以 .userInitiated 优先级提前合成 3 句放在缓冲区，另一个 consumer 只负责播出；
/// 每句合成都有独立的后台任务包裹，句间没有音频时也不会被系统立刻挂起。
@MainActor
final class KokoroPlaybackController: NSObject, AVAudioPlayerDelegate {
    enum PlaybackError: LocalizedError {
        case playbackFailed
        case consecutiveFailures
        case retryFailedAfterPause

        var errorDescription: String? {
            switch self {
            case .playbackFailed:
                return "音频播放失败。"
            case .consecutiveFailures:
                return "Kokoro 连续 3 句合成失败。"
            case .retryFailedAfterPause:
                return "Kokoro 同一句重试后仍失败，且已造成明显停顿。"
            }
        }
    }

    private struct FatalFailure: Error {
        let index: Int
        let error: Error
    }

    private enum SynthesisOutcome {
        case audio(KokoroAudio)
        case cancelled
        case failed(Error, elapsed: TimeInterval)
    }

    var onSentenceStarted: ((Int) -> Void)?
    var onFinished: (() -> Void)?
    /// 不再回退整本；只有连续 3 句失败或同一句重试失败且停顿明显时才调用。
    var onError: ((Error, Int) -> Void)?
    /// 单句最终失败但决定跳过时调用；播放器会继续播下一句。
    var onSentenceSkipped: ((Int, Error) -> Void)?
    /// 音频实际在推进时定期回调，供前台卡死看护使用。
    var onPlaybackProgress: (() -> Void)?

    private let engine: any KokoroSynthesizing
    private let prefetchAhead: Int
    private let noticeablePauseThreshold: TimeInterval

    private var texts: [String] = []
    private var speakerID = 0
    private var speed: Double = 1.0

    private var currentPlayer: AVAudioPlayer?
    private var finishContinuation: CheckedContinuation<Bool, Never>?
    private var runToken: UUID?
    private var producerTask: Task<Void, Never>?
    private var consumerTask: Task<Void, Never>?
    private var progressTimer: Timer?
    private var lastSampledPlayerTime: TimeInterval = 0
    private var currentPlaybackIndex: Int?
    private var currentStartNotified = false
    private var lastSentenceEndUptime: TimeInterval?

    private var nextPlaybackIndex = 0
    private var buffered: [Int: KokoroAudio] = [:]
    private var consumerWaiter: CheckedContinuation<Void, Never>?
    private var producerWaiter: CheckedContinuation<Void, Never>?
    private var producerSignalVersion = 0
    private var producerObservedVersion = 0
    private var fatalFailure: FatalFailure?
    private var consecutiveFailedSentences = 0
    private var isPaused = false

    var isActive: Bool { producerTask != nil || consumerTask != nil }

    init(
        engine: any KokoroSynthesizing = KokoroSpeechEngine.shared,
        prefetchAhead: Int = 3,
        noticeablePauseThreshold: TimeInterval = 2.5
    ) {
        self.engine = engine
        self.prefetchAhead = max(1, prefetchAhead)
        self.noticeablePauseThreshold = noticeablePauseThreshold
        super.init()
    }

    func start(texts: [String], from startIndex: Int, speakerID: Int, speed: Double) {
        stop()
        guard texts.indices.contains(startIndex) else {
            onError?(KokoroSpeechError.emptyText, max(0, startIndex))
            return
        }

        self.texts = texts
        self.speakerID = speakerID
        self.speed = speed
        isPaused = false
        consecutiveFailedSentences = 0
        nextPlaybackIndex = startIndex
        buffered.removeAll(keepingCapacity: true)
        fatalFailure = nil
        lastSentenceEndUptime = nil

        let token = UUID()
        runToken = token
        PlaybackLog.log("kokoro.start index=\(startIndex) count=\(texts.count) speaker=\(speakerID) speed=\(String(format: "%.2f", speed)) prefetchAhead=\(prefetchAhead)")

        producerTask = Task(priority: .userInitiated) { [weak self] in
            await self?.produce(token: token, from: startIndex)
        }
        consumerTask = Task(priority: .userInitiated) { [weak self] in
            await self?.consume(token: token, from: startIndex)
        }
    }

    func pause() {
        guard !isPaused else { return }
        isPaused = true
        stopProgressMonitoring()
        if let player = currentPlayer {
            let position = player.currentTime
            player.pause()
            PlaybackLog.log("kokoro.pause index=\(currentPlaybackIndex ?? -1) positionMs=\(Int((position * 1000).rounded()))")
        } else {
            PlaybackLog.log("kokoro.pause waitingForAudio")
        }
    }

    func resume() {
        guard isPaused else { return }
        isPaused = false
        guard let player = currentPlayer else {
            PlaybackLog.log("kokoro.resume noCurrentPlayer")
            return
        }
        if player.play() {
            PlaybackLog.log("kokoro.resume index=\(currentPlaybackIndex ?? -1) positionMs=\(Int((player.currentTime * 1000).rounded()))")
            if !currentStartNotified {
                notifySentenceStarted()
            } else {
                startProgressMonitoring()
                onPlaybackProgress?()
            }
        } else {
            PlaybackLog.log("kokoro.resume.playFailed index=\(currentPlaybackIndex ?? -1)")
            let continuation = finishContinuation
            finishContinuation = nil
            continuation?.resume(returning: false)
        }
    }

    func stop() {
        let hadActiveWork = runToken != nil || producerTask != nil || consumerTask != nil
        runToken = nil
        producerTask?.cancel()
        producerTask = nil
        consumerTask?.cancel()
        consumerTask = nil
        wakeConsumer()
        signalProducer()
        stopProgressMonitoring()
        if let continuation = finishContinuation {
            finishContinuation = nil
            continuation.resume(returning: false)
        }
        currentPlayer?.stop()
        currentPlayer = nil
        currentPlaybackIndex = nil
        currentStartNotified = false
        texts = []
        buffered.removeAll()
        fatalFailure = nil
        nextPlaybackIndex = 0
        isPaused = false
        lastSentenceEndUptime = nil
        if hadActiveWork {
            PlaybackLog.log("kokoro.stop")
        }
    }

    // MARK: - 合成端（提前 3 句）

    private func produce(token: UUID, from startIndex: Int) async {
        let count = texts.count
        var index = startIndex
        while index < count {
            if Task.isCancelled || runToken != token { return }

            // 只比播放端提前 prefetchAhead 句（默认 3 句），超过就等消费端前进。
            while index >= nextPlaybackIndex + prefetchAhead + 1 {
                if Task.isCancelled || runToken != token { return }
                await waitForProducerWindow()
                if Task.isCancelled || runToken != token { return }
            }
            if Task.isCancelled || runToken != token { return }
            if fatalFailure != nil { return }

            let sentence = texts[index]
            let sanitized = SpeechTextSanitizer.sanitizeForKokoro(sentence)
            if !SpeechTextSanitizer.isSpeakable(sanitized) {
                // 纯符号句不进模型：约 300ms 静音后直接进入下一句。
                buffered[index] = KokoroAudio.silence(duration: 0.3)
                PlaybackLog.log("kokoro.skipPunctuation index=\(index) durationMs=300")
                wakeConsumer()
                index += 1
                continue
            }

            let outcome = await synthesizeSentence(text: sentence, index: index, token: token)
            guard runToken == token, !Task.isCancelled else { return }

            switch outcome {
            case .cancelled:
                return
            case .audio(let audio):
                consecutiveFailedSentences = 0
                buffered[index] = audio
                wakeConsumer()
                index += 1
            case .failed(let error, let elapsed):
                let failedCount = consecutiveFailedSentences + 1
                consecutiveFailedSentences = failedCount
                let elapsedMs = Int((elapsed * 1000).rounded())
                let fatalError: Error?
                if failedCount >= 3 {
                    fatalError = PlaybackError.consecutiveFailures
                } else if elapsed >= noticeablePauseThreshold {
                    fatalError = PlaybackError.retryFailedAfterPause
                } else {
                    fatalError = nil
                }

                if let fatalError {
                    fatalFailure = FatalFailure(index: index, error: fatalError)
                    PlaybackLog.log("kokoro.fatal index=\(index) consecutive=\(failedCount) elapsedMs=\(elapsedMs) reason=\(fatalError.localizedDescription) underlying=\(error.localizedDescription)")
                    wakeConsumer()
                    return
                }

                PlaybackLog.log("kokoro.skip index=\(index) consecutive=\(failedCount) elapsedMs=\(elapsedMs) error=\(error.localizedDescription)")
                onSentenceSkipped?(index, error)
                // 跳过该句但不切换引擎：播约 300ms 静音，然后继续下一句。
                buffered[index] = KokoroAudio.silence(duration: 0.3)
                wakeConsumer()
                index += 1
            }
        }
    }

    private func synthesizeSentence(text: String, index: Int, token: UUID) async -> SynthesisOutcome {
        let startedAt = ProcessInfo.processInfo.systemUptime
        var lastError: Error?

        for attempt in 0..<2 {
            if Task.isCancelled || runToken != token { return .cancelled }
            do {
                let audio = try await synthesizeOnceWithBackgroundTask(text: text, index: index, attempt: attempt)
                if Task.isCancelled || runToken != token { return .cancelled }
                if attempt > 0 {
                    PlaybackLog.log("kokoro.retrySuccess index=\(index) attempts=\(attempt + 1)")
                }
                return .audio(audio)
            } catch is CancellationError {
                return .cancelled
            } catch {
                if Task.isCancelled || runToken != token { return .cancelled }
                lastError = error
                PlaybackLog.log("kokoro.synthFail index=\(index) attempt=\(attempt + 1) error=\(error.localizedDescription)")
                // 丢弃坏状态：下一次调用会重建 SherpaOnnxOfflineTtsWrapper。
                await engine.resetAfterFailure()
                if Task.isCancelled || runToken != token { return .cancelled }
            }
        }

        let elapsed = ProcessInfo.processInfo.systemUptime - startedAt
        return .failed(lastError ?? KokoroSpeechError.emptyAudio, elapsed: elapsed)
    }

    private func synthesizeOnceWithBackgroundTask(text: String, index: Int, attempt: Int) async throws -> KokoroAudio {
        let app = UIApplication.shared
        let startedInBackground = app.applicationState != .active
        var taskID = UIBackgroundTaskIdentifier.invalid
        taskID = app.beginBackgroundTask(withName: "KokoroSynthesis-\(index)-\(attempt)") {
            if taskID != .invalid {
                app.endBackgroundTask(taskID)
                taskID = .invalid
                PlaybackLog.log("kokoro.bgTask.expired index=\(index) attempt=\(attempt + 1)")
            }
        }
        if startedInBackground {
            PlaybackLog.log("kokoro.bgTask.begin index=\(index) attempt=\(attempt + 1) appState=\(app.applicationState.rawValue)")
        }
        defer {
            if taskID != .invalid {
                app.endBackgroundTask(taskID)
                taskID = .invalid
                if startedInBackground {
                    PlaybackLog.log("kokoro.bgTask.end index=\(index) attempt=\(attempt + 1)")
                }
            }
        }
        try Task.checkCancellation()
        return try await engine.synthesize(text: text, speakerID: speakerID, speed: speed)
    }

    // MARK: - 播放端（预先合成、无缝切到下一句）

    private func consume(token: UUID, from startIndex: Int) async {
        do {
            for index in startIndex..<texts.count {
                try Task.checkCancellation()
                guard runToken == token else { return }

                nextPlaybackIndex = index
                signalProducer()
                let audio = try await waitForAudio(at: index, token: token)
                try Task.checkCancellation()
                guard runToken == token else { return }

                let player = try AVAudioPlayer(data: audio.wavData)
                player.delegate = self
                player.prepareToPlay()
                currentPlayer = player
                currentPlaybackIndex = index
                currentStartNotified = false
                lastSampledPlayerTime = 0

                PlaybackLog.log("kokoro.audioReady index=\(index) durationMs=\(Int((player.duration * 1000).rounded())) bufferedAhead=\(max(0, buffered.count))")

                let completed = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                    finishContinuation = continuation
                    if isPaused {
                        // 用户在等音频时按了暂停：先准备好播放器，恢复时再真正开始并记开始时间。
                    } else if player.play() {
                        notifySentenceStarted()
                    } else {
                        finishContinuation = nil
                        continuation.resume(returning: false)
                    }
                }

                stopProgressMonitoring()
                guard runToken == token, !Task.isCancelled else { return }
                currentPlayer = nil
                currentPlaybackIndex = nil
                currentStartNotified = false
                guard completed else { throw PlaybackError.playbackFailed }
            }

            guard runToken == token, !Task.isCancelled else { return }
            producerTask?.cancel()
            producerTask = nil
            signalProducer()
            runToken = nil
            consumerTask = nil
            currentPlayer = nil
            PlaybackLog.log("kokoro.finished")
            onFinished?()
        } catch let fatal as FatalFailure {
            guard runToken == token else { return }
            PlaybackLog.log("kokoro.fallback index=\(fatal.index) reason=\(fatal.error.localizedDescription)")
            let callback = onError
            stop()
            callback?(fatal.error, fatal.index)
        } catch is CancellationError {
            return
        } catch {
            guard runToken == token, !Task.isCancelled else { return }
            let index = currentPlaybackIndex ?? nextPlaybackIndex
            PlaybackLog.log("kokoro.playbackFail index=\(index) error=\(error.localizedDescription)")
            let callback = onError
            stop()
            callback?(error, index)
        }
    }

    private func notifySentenceStarted() {
        guard !currentStartNotified, let index = currentPlaybackIndex, let player = currentPlayer else { return }
        currentStartNotified = true
        let now = ProcessInfo.processInfo.systemUptime
        if let lastEnd = lastSentenceEndUptime {
            let gapMs = Int(((now - lastEnd) * 1000).rounded())
            PlaybackLog.log("sentence.start index=\(index) gapMs=\(gapMs)")
        } else {
            PlaybackLog.log("sentence.start index=\(index) gapMs=first")
        }
        PlaybackLog.log("sentence.audio index=\(index) positionMs=\(Int((player.currentTime * 1000).rounded())) durationMs=\(Int((player.duration * 1000).rounded()))")
        startProgressMonitoring()
        onSentenceStarted?(index)
        onPlaybackProgress?()
    }

    private func waitForAudio(at index: Int, token: UUID) async throws -> KokoroAudio {
        while true {
            try Task.checkCancellation()
            guard runToken == token else { throw CancellationError() }
            if let fatal = fatalFailure, fatal.index <= index {
                throw fatal
            }
            if let audio = buffered.removeValue(forKey: index) {
                return audio
            }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                consumerWaiter = continuation
            }
        }
    }

    // MARK: - 播放器进度与代理

    private func startProgressMonitoring() {
        stopProgressMonitoring()
        lastSampledPlayerTime = currentPlayer?.currentTime ?? 0
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.samplePlaybackProgress()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        progressTimer = timer
    }

    private func stopProgressMonitoring() {
        progressTimer?.invalidate()
        progressTimer = nil
    }

    private func samplePlaybackProgress() {
        guard !isPaused, let player = currentPlayer, player.isPlaying else { return }
        let now = player.currentTime
        if now > lastSampledPlayerTime + 0.1 {
            lastSampledPlayerTime = now
            onPlaybackProgress?()
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        guard player === currentPlayer else { return }
        stopProgressMonitoring()
        if let index = currentPlaybackIndex {
            PlaybackLog.log("sentence.end index=\(index) success=\(flag) playedMs=\(Int((player.currentTime * 1000).rounded()))")
        }
        lastSentenceEndUptime = ProcessInfo.processInfo.systemUptime
        let continuation = finishContinuation
        finishContinuation = nil
        continuation?.resume(returning: flag)
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        guard player === currentPlayer else { return }
        stopProgressMonitoring()
        if let index = currentPlaybackIndex {
            PlaybackLog.log("sentence.end index=\(index) success=false decodeError=\(error?.localizedDescription ?? "unknown")")
        }
        lastSentenceEndUptime = ProcessInfo.processInfo.systemUptime
        let continuation = finishContinuation
        finishContinuation = nil
        continuation?.resume(returning: false)
    }

    // MARK: - 生产/消费等待信号

    private func wakeConsumer() {
        if let waiter = consumerWaiter {
            consumerWaiter = nil
            waiter.resume()
        }
    }

    private func signalProducer() {
        producerSignalVersion &+= 1
        if let waiter = producerWaiter {
            producerWaiter = nil
            waiter.resume()
        }
    }

    private func waitForProducerWindow() async {
        if producerObservedVersion != producerSignalVersion {
            producerObservedVersion = producerSignalVersion
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            producerWaiter = continuation
        }
        producerObservedVersion = producerSignalVersion
    }
}
