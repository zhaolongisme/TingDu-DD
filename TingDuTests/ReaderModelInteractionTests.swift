import XCTest
import AVFoundation
@testable import TingDu

/// 用系统通知验证朗读状态机对“打断/恢复”和“耳机拔出”的反应。
/// 这些测试不依赖真机或人工操作，属于模拟器可执行的通知级回归。
@MainActor
final class ReaderModelInteractionTests: XCTestCase {
    private struct Environment {
        let root: URL
        let model: ReaderModel
    }

    private func makeEnvironment() async throws -> Environment {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("TingDuInteractionTests-\(UUID().uuidString)", isDirectory: true)
        let documents = root.appendingPathComponent("Documents", isDirectory: true)
        let support = root.appendingPathComponent("Support", isDirectory: true)
        try fm.createDirectory(at: documents, withIntermediateDirectories: true)
        try fm.createDirectory(at: support, withIntermediateDirectories: true)

        let store = BookStore(documentsDirectory: documents, applicationSupportDirectory: support)
        let source = root.appendingPathComponent("朗读交互测试.txt")
        let text = """
        第一章 朗读测试

        这是第一句话，用来验证打断和恢复朗读。这是第二句话，内容稍微长一点，确保朗读不会瞬间结束。这是第三句话，用来让音频持续足够长的时间。
        """
        try text.write(to: source, atomically: true, encoding: .utf8)

        let book = try await store.importFile(source, preferredName: "朗读交互测试.txt")
        let model = ReaderModel(book: book, store: store)
        await model.load()
        return Environment(root: root, model: model)
    }

    private func cleanup(_ environment: Environment) {
        environment.model.shutdown()
        try? FileManager.default.removeItem(at: environment.root)
    }

    /// 测试会写入 tts.voice / tts.speed，结束后恢复，避免污染后续 UI 测试。
    private func preserveDefaults() -> () -> Void {
        let defaults = UserDefaults.standard
        let voice = defaults.object(forKey: "tts.voice")
        let speed = defaults.object(forKey: "tts.speed")
        return {
            if let voice { defaults.set(voice, forKey: "tts.voice") } else { defaults.removeObject(forKey: "tts.voice") }
            if let speed { defaults.set(speed, forKey: "tts.speed") } else { defaults.removeObject(forKey: "tts.speed") }
        }
    }

    private func selectSystemVoiceIfAvailable(_ model: ReaderModel) throws {
        guard let voice = model.availableVoices.first(where: { $0.engine == .system }) else {
            throw XCTSkip("当前模拟器没有可用的中文系统语音，跳过通知处理测试")
        }
        model.selectVoice(voice)
    }

    private func postInterruption(
        _ type: AVAudioSession.InterruptionType,
        session: AVAudioSession,
        options: AVAudioSession.InterruptionOptions = []
    ) {
        var info: [AnyHashable: Any] = [
            AVAudioSessionInterruptionTypeKey: NSNumber(value: type.rawValue)
        ]
        if type == .ended {
            info[AVAudioSessionInterruptionOptionKey] = NSNumber(value: options.rawValue)
        }
        NotificationCenter.default.post(
            name: AVAudioSession.interruptionNotification,
            object: session,
            userInfo: info
        )
    }

    func testInterruptionPausesAndResumes() async throws {
        let environment = try await makeEnvironment()
        let restoreDefaults = preserveDefaults()
        defer {
            restoreDefaults()
            cleanup(environment)
        }

        XCTAssertTrue(environment.model.isReady)
        try selectSystemVoiceIfAvailable(environment.model)
        environment.model.setSpeed(1.0)
        environment.model.togglePlayPause()
        XCTAssertTrue(environment.model.isPlaying)

        let session = AVAudioSession.sharedInstance()
        postInterruption(.began, session: session)
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertFalse(environment.model.isPlaying)
        XCTAssertTrue(environment.model.isPaused)

        postInterruption(.ended, session: session, options: .shouldResume)
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertTrue(environment.model.isPlaying)
        XCTAssertFalse(environment.model.isPaused)
    }

    func testRouteChangePausesOnHeadphonesDisconnect() async throws {
        let environment = try await makeEnvironment()
        let restoreDefaults = preserveDefaults()
        defer {
            restoreDefaults()
            cleanup(environment)
        }

        XCTAssertTrue(environment.model.isReady)
        try selectSystemVoiceIfAvailable(environment.model)
        environment.model.setSpeed(1.0)
        environment.model.togglePlayPause()
        XCTAssertTrue(environment.model.isPlaying)

        let session = AVAudioSession.sharedInstance()
        NotificationCenter.default.post(
            name: AVAudioSession.routeChangeNotification,
            object: session,
            userInfo: [
                AVAudioSessionRouteChangeReasonKey: NSNumber(
                    value: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
                )
            ]
        )
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertFalse(environment.model.isPlaying)
        XCTAssertTrue(environment.model.isPaused)
    }
}
