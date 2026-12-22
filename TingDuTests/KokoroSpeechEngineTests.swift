import XCTest
import AVFoundation
@testable import TingDu

final class KokoroSpeechEngineTests: XCTestCase {
    func testBundledResourcesContainAllRequiredFiles() throws {
        let directory = try XCTUnwrap(KokoroResources.directoryURL(), "没有在 App Bundle 里找到 Kokoro 模型目录")
        XCTAssertTrue(KokoroResources.hasRequiredFiles(directory))
    }

    func testChineseVoiceListHasV10Voices() {
        let voices = SpeechVoice.kokoroVoices
        XCTAssertEqual(voices.count, 8)
        XCTAssertEqual(voices.compactMap(\.speakerID), Array(45...52))
        XCTAssertTrue(voices.allSatisfy { $0.engine == .kokoro })
        XCTAssertEqual(voices.first { $0.id == "kokoro:47" }?.name, "晓晓")
    }

    // MARK: - 送入 TTS 前的文本清洗

    func testSpeechSanitizerNormalizesEllipsesAndWhitespace() {
        XCTAssertEqual(
            SpeechTextSanitizer.sanitizeForKokoro("你 好……世界 ... 再见"),
            "你 好……世界 …… 再见"
        )
        XCTAssertEqual(
            SpeechTextSanitizer.sanitizeForKokoro("你\u{3000}好\n世界"),
            "你 好 世界"
        )
        XCTAssertEqual(
            SpeechTextSanitizer.sanitizeForKokoro("3.14 和 A.B"),
            "3.14 和 A.B"
        )
        XCTAssertEqual(SpeechTextSanitizer.sanitizeForKokoro("……   "), "")
        XCTAssertEqual(
            SpeechTextSanitizer.sanitizeForKokoro("你好. ． 。 · ⋯ …！！"),
            "你好……！！"
        )
        XCTAssertEqual(
            SpeechTextSanitizer.sanitizeForKokoro("你\u{200B}好\u{FEFF}世界"),
            "你好世界"
        )
    }

    func testSpeechSanitizerDropsDecorativeRunsAndBracketOnlyGroups() {
        XCTAssertEqual(
            SpeechTextSanitizer.sanitizeForKokoro("【……】你好（!!!）[]() 世界"),
            "你好 世界"
        )
        XCTAssertEqual(
            SpeechTextSanitizer.sanitizeForKokoro("—— —— ～～～ *** === ### 正常"),
            "正常"
        )
        XCTAssertEqual(
            SpeechTextSanitizer.sanitizeForKokoro("你好—世界"),
            "你好—世界"
        )
    }

    func testSpeechSanitizerSpeakability() {
        XCTAssertFalse(SpeechTextSanitizer.isSpeakable(""))
        XCTAssertFalse(SpeechTextSanitizer.isSpeakable("……"))
        XCTAssertFalse(SpeechTextSanitizer.isSpeakable("——"))
        XCTAssertFalse(SpeechTextSanitizer.isSpeakable("【】！！！"))
        XCTAssertTrue(SpeechTextSanitizer.isSpeakable("3.14"))
        XCTAssertTrue(SpeechTextSanitizer.isSpeakable("ABC"))
        XCTAssertTrue(SpeechTextSanitizer.isSpeakable("你好"))
    }

    /// 用户提供的验收文本：清洗后每句必须仍有可朗读内容，长点号串只能变成单个 “……”。
    func testAcceptancePunctuationSampleIsSanitized() {
        let text = "[啊]................吖。吖。......吖..........吖............吖。正常一句话。………………后面还有一句。"
        let nsText = text as NSString
        let ranges = NovelParser.sentences(in: nsText, range: NSRange(location: 0, length: nsText.length))
        let cleaned = ranges
            .map { SpeechTextSanitizer.sanitizeForKokoro(nsText.substring(with: $0)) }
            .filter { SpeechTextSanitizer.isSpeakable($0) }

        XCTAssertFalse(cleaned.isEmpty)
        XCTAssertTrue(cleaned.contains("正常一句话"))
        XCTAssertTrue(cleaned.contains("后面还有一句"))
        for sentence in cleaned {
            XCTAssertFalse(sentence.contains(".."), "不应残留连续 ASCII 句点：\(sentence)")
            XCTAssertFalse(sentence.contains("…… ……"), "多个点号串应各自折叠：\(sentence)")
            XCTAssertFalse(sentence.hasPrefix("。"), "句首点号应清除：\(sentence)")
            XCTAssertFalse(sentence.hasSuffix("。"), "句尾点号应清除：\(sentence)")
        }
        let first = cleaned.first ?? ""
        XCTAssertFalse(first.contains("................"), "长点号串没有被折叠：\(first)")
    }

    /// 验收文本逐句走真实 Kokoro 合成：可读句必须产出有效音频，纯符号句必须产出静音而不是抛错。
    func testAcceptanceSampleAllSentencesSynthesize() async throws {
        let sample = "[啊]................吖。吖。......吖..........吖............吖。正常一句话。………………后面还有一句。"
        let nsSample = sample as NSString
        let ranges = NovelParser.sentences(
            in: nsSample,
            range: NSRange(location: 0, length: nsSample.length)
        )
        XCTAssertFalse(ranges.isEmpty)

        let engine = KokoroSpeechEngine()
        var speakableCount = 0
        for range in ranges {
            let raw = nsSample.substring(with: range)
            let cleaned = SpeechTextSanitizer.sanitizeForKokoro(raw)
            let audio = try await engine.synthesize(text: raw, speakerID: 45, speed: 1.0)
            XCTAssertTrue(audio.isValidWAV, "非法 WAV：\(cleaned)")
            XCTAssertTrue(
                KokoroAudio.validateWAV(audio.wavData, expectedFrameCount: audio.samples.count),
                "WAV 校验失败：\(cleaned)"
            )
            if SpeechTextSanitizer.isSpeakable(cleaned) {
                speakableCount += 1
                XCTAssertGreaterThan(audio.samples.count, 7200, "可读句只生成了静音：\(cleaned)")
            } else {
                XCTAssertEqual(audio.samples.count, 7200, "纯符号句应生成 0.3 秒静音：\(cleaned)")
            }
        }
        XCTAssertGreaterThan(speakableCount, 0)
    }

    // MARK: - 音频质量

    func testSynthesizesOfflineChineseAudio() async throws {
        let engine = KokoroSpeechEngine()
        let audio = try await engine.synthesize(
            text: "你好，这是一段离线语音测试。",
            speakerID: 47,
            speed: 1.0
        )
        XCTAssertEqual(audio.sampleRate, 24000)
        XCTAssertGreaterThan(audio.samples.count, 24_000 / 2)
        XCTAssertTrue(audio.isValidWAV)
        XCTAssertTrue(KokoroAudio.validateWAV(audio.wavData, expectedFrameCount: audio.samples.count))
        XCTAssertEqual(audio.wavData.count, 44 + audio.samples.count * 2)
        XCTAssertEqual(audio.samples.dropLast(3600).map { abs($0) }.max() ?? 0, 0.9, accuracy: 0.0005)
        XCTAssertTrue(audio.samples.suffix(3600).allSatisfy { $0 == 0 })
    }

    func testPurePunctuationSynthesizesValidSilence() async throws {
        let engine = KokoroSpeechEngine()
        let audio = try await engine.synthesize(
            text: "【……】...——！！！",
            speakerID: 47,
            speed: 1.0
        )
        XCTAssertEqual(audio.sampleRate, 24000)
        XCTAssertEqual(audio.samples.count, 7200)
        XCTAssertTrue(audio.samples.allSatisfy { $0 == 0 })
        XCTAssertTrue(audio.isValidWAV)
        XCTAssertEqual(audio.wavData.count, 44 + 7200 * 2)
    }

    func testAudioNormalizationResamplingAndTailPadding() {
        let audio = KokoroAudio(
            samples: [Float](repeating: 0.1, count: 1600),
            sampleRate: 16000
        )
        XCTAssertEqual(audio.sampleRate, 24000)
        XCTAssertEqual(audio.samples.count, 6000)
        XCTAssertEqual(audio.samples.dropLast(3600).map { abs($0) }.max() ?? 0, 0.9, accuracy: 0.0005)
        XCTAssertTrue(audio.samples.suffix(3600).allSatisfy { $0 == 0 })
        XCTAssertTrue(audio.isValidWAV)
        XCTAssertTrue(KokoroAudio.validateWAV(audio.wavData, expectedFrameCount: 6000))

        var broken = audio.wavData
        broken[24] = 0
        XCTAssertFalse(KokoroAudio.validateWAV(broken))
    }
}

// MARK: - 失败重试/降级与队列

private actor MockKokoroEngine: KokoroSynthesizing {
    enum Failure: Error, LocalizedError {
        case mock
        var errorDescription: String? { "mock 合成失败" }
    }

    private var outcomes: [Bool]
    private let audio: KokoroAudio
    private let delayNanoseconds: UInt64
    private(set) var calls = 0
    private(set) var resets = 0

    init(
        outcomes: [Bool],
        audio: KokoroAudio = KokoroAudio.silence(duration: 0.05),
        delayNanoseconds: UInt64 = 0
    ) {
        self.outcomes = outcomes
        self.audio = audio
        self.delayNanoseconds = delayNanoseconds
    }

    func synthesize(text: String, speakerID: Int, speed: Double) async throws -> KokoroAudio {
        calls += 1
        if delayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: delayNanoseconds)
        }
        let succeeds = outcomes.isEmpty ? true : outcomes.removeFirst()
        if succeeds {
            return audio
        }
        throw Failure.mock
    }

    func resetAfterFailure() async {
        resets += 1
    }
}

@MainActor
final class KokoroPlaybackControllerTests: XCTestCase {
    override func setUp() {
        super.setUp()
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)
    }

    func testSingleFailureRetriesWithoutSwitching() async throws {
        let mock = MockKokoroEngine(outcomes: [false, true, true])
        let controller = KokoroPlaybackController(
            engine: mock,
            prefetchAhead: 2,
            noticeablePauseThreshold: 2.5
        )
        defer { controller.stop() }

        let finished = expectation(description: "finished after skip")
        var skippedCount = 0
        var errors: [Error] = []

        controller.onSentenceSkipped = { index, _ in
            skippedCount += 1
        }
        controller.onError = { _, _ in
            errors.append(MockKokoroEngine.Failure.mock)
        }
        controller.onFinished = {
            finished.fulfill()
        }

        controller.start(texts: ["第一句。", "第二句。"], from: 0, speakerID: 47, speed: 1.0)
        await fulfillment(of: [finished], timeout: 8)

        let calls = await mock.calls
        let resets = await mock.resets
        XCTAssertEqual(calls, 3, "第一句首次失败+重试成功，第二句一次成功")
        XCTAssertEqual(resets, 1, "同一句首次失败后应 reset 一次再重试")
        XCTAssertEqual(skippedCount, 0)
        XCTAssertTrue(errors.isEmpty)
        XCTAssertFalse(controller.isActive)
    }

    func testThreeConsecutiveFailuresFallBackOnce() async throws {
        let mock = MockKokoroEngine(outcomes: Array(repeating: false, count: 6))
        let controller = KokoroPlaybackController(
            engine: mock,
            prefetchAhead: 3,
            noticeablePauseThreshold: 2.5
        )
        defer { controller.stop() }

        let skipped = expectation(description: "two sentences skipped")
        skipped.expectedFulfillmentCount = 2
        let fatal = expectation(description: "fallback once")

        var skippedIndices: [Int] = []
        var finishedCount = 0
        controller.onSentenceSkipped = { index, _ in
            skippedIndices.append(index)
            skipped.fulfill()
        }
        controller.onError = { error, index in
            XCTAssertEqual(index, 2)
            if let playbackError = error as? KokoroPlaybackController.PlaybackError {
                switch playbackError {
                case .consecutiveFailures:
                    break
                default:
                    XCTFail("意外的错误类型：\(playbackError)")
                }
            } else {
                XCTFail("意外的错误：\(error)")
            }
            fatal.fulfill()
        }
        controller.onFinished = {
            finishedCount += 1
        }

        controller.start(
            texts: ["第一句。", "第二句。", "第三句。"],
            from: 0,
            speakerID: 47,
            speed: 1.0
        )
        await fulfillment(of: [skipped, fatal], timeout: 10)

        XCTAssertEqual(skippedIndices, [0, 1])
        XCTAssertEqual(finishedCount, 0)
        let calls = await mock.calls
        let resets = await mock.resets
        XCTAssertEqual(calls, 6)
        XCTAssertEqual(resets, 6)
        XCTAssertFalse(controller.isActive)
    }

    func testRetryThatCausesNoticeablePauseFallsBack() async throws {
        let mock = MockKokoroEngine(
            outcomes: [false, false],
            delayNanoseconds: 120_000_000
        )
        let controller = KokoroPlaybackController(
            engine: mock,
            prefetchAhead: 1,
            noticeablePauseThreshold: 0.2
        )
        defer { controller.stop() }

        let fatal = expectation(description: "fallback after noticeable pause")
        controller.onError = { error, index in
            XCTAssertEqual(index, 0)
            if let playbackError = error as? KokoroPlaybackController.PlaybackError {
                switch playbackError {
                case .retryFailedAfterPause:
                    break
                default:
                    XCTFail("意外的错误类型：\(playbackError)")
                }
            } else {
                XCTFail("意外的错误：\(error)")
            }
            fatal.fulfill()
        }
        controller.onFinished = {
            XCTFail("失败句不应被当成正常播完")
        }
        controller.onSentenceSkipped = { _, _ in
            XCTFail("停顿明显时不应静默跳过")
        }

        controller.start(texts: ["只有一句。"], from: 0, speakerID: 47, speed: 1.0)
        await fulfillment(of: [fatal], timeout: 5)

        let calls = await mock.calls
        XCTAssertEqual(calls, 2)
        XCTAssertFalse(controller.isActive)
    }
}
