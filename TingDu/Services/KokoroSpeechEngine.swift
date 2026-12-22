import Foundation
import SherpaOnnx

/// 朗读诊断日志：写到系统日志和 App 沙盒内的 TingDu/playback.log。
/// 只记录句号、时间和状态，不记录小说原文，用于判断后台是否被系统挂起。
enum PlaybackLog {
    private static let queue = DispatchQueue(label: "com.zhaolong.reader.playback-log", qos: .utility)
    private static let fileURL: URL? = {
        let fm = FileManager.default
        guard let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let directory = base.appendingPathComponent("TingDu", isDirectory: true)
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("playback.log", isDirectory: false)
        if let attrs = try? fm.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? NSNumber,
           size.intValue > 1_000_000 {
            try? fm.removeItem(at: url)
        }
        return url
    }()
    private static var fileHandle: FileHandle?
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    static func log(_ event: String) {
        let date = Date()
        queue.async {
            let line = "[\(formatter.string(from: date))] \(event)\n"
            NSLog("[TingDuPlayback] %@", event)
            guard let url = fileURL else { return }
            if fileHandle == nil {
                if !FileManager.default.fileExists(atPath: url.path) {
                    _ = FileManager.default.createFile(atPath: url.path, contents: nil)
                }
                fileHandle = try? FileHandle(forWritingTo: url)
                fileHandle?.seekToEndOfFile()
            }
            if let handle = fileHandle, let data = line.data(using: .utf8) {
                handle.write(data)
            }
        }
    }

    static func path() -> String? { fileURL?.path }
}

/// Kokoro 模型文件在 App bundle 里的位置。
enum KokoroResources {
    static let folderName = "Kokoro"
    static let modelFileNames = ["model.onnx"]
    static let requiredFileNames = [
        "voices.bin",
        "tokens.txt",
        "lexicon-us-en.txt",
        "lexicon-zh.txt",
        "number-zh.fst",
        "date-zh.fst",
        "phone-zh.fst"
    ]
    static let requiredDirectoryNames: [String] = []

    private final class BundleToken {}

    static func isAvailable() -> Bool {
        directoryURL() != nil
    }

    static func directoryURL() -> URL? {
        for bundle in [Bundle.main, Bundle(for: BundleToken.self)] {
            if let url = directoryURL(in: bundle) {
                return url
            }
        }
        return nil
    }

    static func directoryURL(in bundle: Bundle) -> URL? {
        if let resources = bundle.resourceURL {
            let folder = resources.appendingPathComponent(folderName, isDirectory: true)
            if hasRequiredFiles(folder) { return folder }
            // 兼容被展平到 bundle 根目录的构建方式。
            if hasRequiredFiles(resources) { return resources }
        }
        if let folder = bundle.url(forResource: folderName, withExtension: nil),
           hasRequiredFiles(folder) {
            return folder
        }
        return nil
    }

    static func hasRequiredFiles(_ directory: URL) -> Bool {
        guard modelFileName(in: directory) != nil else { return false }
        let fileManager = FileManager.default
        let filesOK = requiredFileNames.allSatisfy { name in
            fileManager.fileExists(atPath: directory.appendingPathComponent(name).path)
        }
        let directoriesOK = requiredDirectoryNames.allSatisfy { name in
            var isDirectory: ObjCBool = false
            let path = directory.appendingPathComponent(name).path
            return fileManager.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
        }
        return filesOK && directoriesOK
    }

    static func modelFileName(in directory: URL) -> String? {
        let fileManager = FileManager.default
        return modelFileNames.first { name in
            fileManager.fileExists(atPath: directory.appendingPathComponent(name).path)
        }
    }
}

struct KokoroAudio: Sendable {
    static let standardSampleRate = 24000
    static let peakTarget: Float = 0.9
    static let trailingSilenceSeconds: TimeInterval = 0.15

    let samples: [Float]
    let sampleRate: Int
    /// 在推理 actor 内生成：统一 24 kHz / 单声道 / 16-bit PCM，避免逐样本转码占用 UI 主线程。
    let wavData: Data

    /// 语音句：重采样到 24 kHz、峰值归一到 0.9、首尾 5 ms 淡化，再追加 150 ms 静音。
    init(samples: [Float], sampleRate: Int) {
        let rate = sampleRate > 0 ? sampleRate : Self.standardSampleRate
        var clean = samples.map { $0.isFinite ? $0 : 0 }
        if rate != Self.standardSampleRate {
            clean = Self.resample(clean, from: rate, to: Self.standardSampleRate)
        }
        clean = Self.peakNormalized(clean, target: Self.peakTarget)
        Self.applyEdgeFades(&clean, fadeCount: 120)
        let padCount = Int((Self.trailingSilenceSeconds * Double(Self.standardSampleRate)).rounded())
        if padCount > 0 {
            clean.append(contentsOf: [Float](repeating: 0, count: padCount))
        }
        self.samples = clean
        self.sampleRate = Self.standardSampleRate
        self.wavData = Self.makeWAVData(samples: clean)
    }

    /// 只含静音的音频（纯标点句、失败跳过）；不追加尾部静音。
    private init(silenceDuration: TimeInterval) {
        let count = max(0, Int((silenceDuration * Double(Self.standardSampleRate)).rounded()))
        let silence = [Float](repeating: 0, count: count)
        self.samples = silence
        self.sampleRate = Self.standardSampleRate
        self.wavData = Self.makeWAVData(samples: silence)
    }

    static func silence(duration: TimeInterval) -> KokoroAudio {
        KokoroAudio(silenceDuration: max(0, duration))
    }

    var isValidWAV: Bool {
        Self.validateWAV(wavData, expectedSampleRate: Self.standardSampleRate, expectedFrameCount: samples.count)
    }

    private static func resample(_ input: [Float], from sourceRate: Int, to targetRate: Int) -> [Float] {
        guard sourceRate > 0, sourceRate != targetRate, !input.isEmpty else { return input }
        let ratio = Double(sourceRate) / Double(targetRate)
        let outputCount = max(1, Int((Double(input.count) / ratio).rounded()))
        var output = [Float](repeating: 0, count: outputCount)
        for index in 0..<outputCount {
            let position = Double(index) * ratio
            let lower = min(input.count - 1, max(0, Int(position)))
            let upper = min(input.count - 1, lower + 1)
            let fraction = Float(position - Double(lower))
            output[index] = input[lower] + (input[upper] - input[lower]) * fraction
        }
        return output
    }

    private static func peakNormalized(_ input: [Float], target: Float) -> [Float] {
        var peak: Float = 0
        for sample in input { peak = max(peak, abs(sample)) }
        // 极低电平视为静音，避免把底噪放大成刺耳声音。
        guard peak > 0.0005 else { return input }
        let scale = target / peak
        return input.map { $0 * scale }
    }

    private static func applyEdgeFades(_ samples: inout [Float], fadeCount: Int) {
        guard fadeCount > 0, samples.count > fadeCount * 2 else { return }
        let denominator = Float(fadeCount)
        for index in 0..<fadeCount {
            let gain = Float(index) / denominator
            samples[index] *= gain
            samples[samples.count - 1 - index] *= gain
        }
    }

    private static func makeWAVData(samples: [Float]) -> Data {
        let sampleRate = Self.standardSampleRate
        let count = samples.count
        let dataSize = count * MemoryLayout<Int16>.size
        var data = Data(capacity: 44 + dataSize)

        data.appendASCII("RIFF")
        data.appendLittleEndian(UInt32(36 + dataSize))
        data.appendASCII("WAVE")
        data.appendASCII("fmt ")
        data.appendLittleEndian(UInt32(16))
        data.appendLittleEndian(UInt16(1)) // PCM
        data.appendLittleEndian(UInt16(1)) // mono
        data.appendLittleEndian(UInt32(sampleRate))
        data.appendLittleEndian(UInt32(sampleRate * 2))
        data.appendLittleEndian(UInt16(2))
        data.appendLittleEndian(UInt16(16))
        data.appendASCII("data")
        data.appendLittleEndian(UInt32(dataSize))

        var pcm = [UInt16](repeating: 0, count: count)
        for index in 0..<count {
            let clamped = max(-1, min(1, samples[index]))
            let value = Int16((clamped * 32767).rounded())
            pcm[index] = UInt16(bitPattern: value)
        }
        pcm.withUnsafeBytes { raw in
            data.append(contentsOf: raw)
        }
        return data
    }

    /// 严格校验本 App 生成的 canonical PCM WAV 头、采样率、声道、位深和数据长度。
    static func validateWAV(_ data: Data, expectedSampleRate: Int = 24000, expectedFrameCount: Int? = nil) -> Bool {
        guard data.count >= 44 else { return false }
        guard data.asciiString(in: 0..<4) == "RIFF",
              data.asciiString(in: 8..<12) == "WAVE",
              data.asciiString(in: 12..<16) == "fmt ",
              data.asciiString(in: 36..<40) == "data" else { return false }
        let riffSize = Int(data.littleEndianUInt32(at: 4))
        let fmtSize = Int(data.littleEndianUInt32(at: 16))
        let audioFormat = data.littleEndianUInt16(at: 20)
        let channels = data.littleEndianUInt16(at: 22)
        let sampleRate = Int(data.littleEndianUInt32(at: 24))
        let byteRate = Int(data.littleEndianUInt32(at: 28))
        let blockAlign = data.littleEndianUInt16(at: 32)
        let bitsPerSample = data.littleEndianUInt16(at: 34)
        let dataSize = Int(data.littleEndianUInt32(at: 40))
        guard riffSize == data.count - 8,
              fmtSize == 16,
              audioFormat == 1,
              channels == 1,
              sampleRate == expectedSampleRate,
              byteRate == expectedSampleRate * 2,
              blockAlign == 2,
              bitsPerSample == 16,
              dataSize == data.count - 44,
              dataSize % 2 == 0 else { return false }
        if let expectedFrameCount {
            return dataSize == expectedFrameCount * 2
        }
        return true
    }
}

/// 只作用于送入 TTS 的文本。阅读页原文、句子 NSRange、高亮和断点续读偏移完全不受影响。
enum SpeechTextSanitizer {
    private static let dotValues: Set<UInt32> = [0x002E, 0xFF0E, 0x3002, 0x00B7, 0x22EF, 0x2026]
    private static let zeroWidthValues: Set<UInt32> = [0x200B, 0x200C, 0x200D, 0xFEFF, 0x2060, 0x00AD]
    private static let decorativeValues: Set<UInt32> = [
        0x002D, 0x2010, 0x2011, 0x2012, 0x2013, 0x2014, 0x2015, 0x2212, // - ‐ ‑ ‒ – — ― −
        0x007E, 0xFF5E, 0x005F, 0xFF3F, 0x002A, 0xFF0A, 0x003D, 0xFF1D,
        0x0023, 0xFF03, 0x007C, 0xFF5C, 0x005C, 0xFF3C, 0x002F, 0xFF0F,
        0x005E, 0xFF3E, 0x002B, 0xFF0B,
        0x2022, 0x25CF, 0x25CB, 0x25A0, 0x25A1, 0x25C6, 0x25C7, 0x2605, 0x2606,
        0x25B2, 0x25B3, 0x25BC, 0x25BD, 0x2588, 0x2593, 0x2592, 0x2591
    ]

    static func sanitizeForKokoro(_ text: String) -> String {
        let scalars = removeBracketOnlyGroups(Array(text.unicodeScalars))
        var output: [Unicode.Scalar] = []
        output.reserveCapacity(scalars.count)
        var pendingSpace = false
        var index = 0
        let ellipsis = Unicode.Scalar(0x2026)!

        func appendScalar(_ scalar: Unicode.Scalar) {
            if pendingSpace {
                if let last = output.last, last != " " {
                    output.append(" ")
                }
                pendingSpace = false
            }
            output.append(scalar)
        }

        while index < scalars.count {
            let scalar = scalars[index]
            let value = scalar.value

            if dotValues.contains(value) {
                // 连续的省略号/句点可能被空格拆开（如 “. ． 。 · ⋯ …”）。
                // 长度 ≥ 2 的点号混合串统一折叠为一个 “……”；单个普通句点保留（小数、缩写）。
                var cursor = index
                var lastDot = index
                var dotCount = 0
                while cursor < scalars.count {
                    let nextValue = scalars[cursor].value
                    if dotValues.contains(nextValue) {
                        dotCount += 1
                        lastDot = cursor
                        cursor += 1
                    } else if isWhitespace(scalars[cursor]) || zeroWidthValues.contains(nextValue) {
                        cursor += 1
                    } else {
                        break
                    }
                }
                if dotCount >= 2 {
                    appendScalar(ellipsis)
                    appendScalar(ellipsis)
                    index = lastDot + 1
                } else {
                    appendScalar(scalar)
                    index += 1
                }
                continue
            }

            if zeroWidthValues.contains(value) {
                index += 1
                continue
            }
            if isWhitespace(scalar) {
                pendingSpace = true
                index += 1
                continue
            }
            if decorativeValues.contains(value) {
                var end = index
                while end < scalars.count, decorativeValues.contains(scalars[end].value) { end += 1 }
                if end - index == 1 {
                    appendScalar(scalar)
                }
                index = end
                continue
            }
            appendScalar(scalar)
            index += 1
        }

        var lower = 0
        var upper = output.count
        while lower < upper, isTrimmedScalar(output[lower]) { lower += 1 }
        while upper > lower, isTrimmedScalar(output[upper - 1]) { upper -= 1 }
        return String(String.UnicodeScalarView(output[lower..<upper]))
    }

    /// 清洗后的文本是否还有可发音的汉字、字母或数字；纯标点句不应送入 TTS。
    static func isSpeakable(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: isSpeakableScalar)
    }

    private static func removeBracketOnlyGroups(_ input: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var output: [Unicode.Scalar] = []
        output.reserveCapacity(input.count)
        var index = 0
        while index < input.count {
            let scalar = input[index]
            if let closing = closingBracket(for: scalar) {
                var depth = 1
                var cursor = index + 1
                while cursor < input.count {
                    if input[cursor] == scalar {
                        depth += 1
                    } else if input[cursor] == closing {
                        depth -= 1
                        if depth == 0 { break }
                    }
                    cursor += 1
                }
                if depth == 0 {
                    let hasText = input[(index + 1)..<cursor].contains(where: isSpeakableScalar)
                    if !hasText {
                        index = cursor + 1
                        continue
                    }
                }
            }
            output.append(scalar)
            index += 1
        }
        return output
    }

    private static func closingBracket(for scalar: Unicode.Scalar) -> Unicode.Scalar? {
        switch scalar.value {
        case 0x3010: return Unicode.Scalar(0x3011) // 【】
        case 0x005B: return Unicode.Scalar(0x005D) // []
        case 0xFF08: return Unicode.Scalar(0xFF09) // （）
        case 0x0028: return Unicode.Scalar(0x0029) // ()
        default: return nil
        }
    }

    private static func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value == 0x3000 || CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    private static func isDot(_ scalar: Unicode.Scalar) -> Bool {
        dotValues.contains(scalar.value)
    }

    private static func isTrimmedScalar(_ scalar: Unicode.Scalar) -> Bool {
        isWhitespace(scalar) || isDot(scalar) || zeroWidthValues.contains(scalar.value)
    }

    private static func isSpeakableScalar(_ scalar: Unicode.Scalar) -> Bool {
        if CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar) {
            return true
        }
        switch scalar.value {
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2FA1F,
             0x3040...0x30FF, 0xAC00...0xD7AF:
            return true
        default:
            return false
        }
    }
}

private extension Data {
    mutating func appendASCII(_ string: String) {
        append(contentsOf: Array(string.utf8))
    }

    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { raw in
            append(contentsOf: raw)
        }
    }

    func asciiString(in range: Range<Int>) -> String? {
        guard range.lowerBound >= 0, range.upperBound <= count else { return nil }
        return String(bytes: self[range], encoding: .ascii)
    }

    func littleEndianUInt16(at offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= count else { return 0 }
        let start = startIndex + offset
        return UInt16(self[start]) | (UInt16(self[start + 1]) << 8)
    }

    func littleEndianUInt32(at offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= count else { return 0 }
        let start = startIndex + offset
        return UInt32(self[start])
            | (UInt32(self[start + 1]) << 8)
            | (UInt32(self[start + 2]) << 16)
            | (UInt32(self[start + 3]) << 24)
    }
}

enum KokoroSpeechError: LocalizedError {
    case emptyText
    case missingResources
    case initializationFailed
    case invalidSpeaker(Int)
    case emptyAudio
    case invalidAudio

    var errorDescription: String? {
        switch self {
        case .emptyText:
            return "要朗读的文本是空的。"
        case .missingResources:
            return "设备里没有找到 Kokoro 模型文件。"
        case .initializationFailed:
            return "Kokoro 语音引擎初始化失败。"
        case .invalidSpeaker(let id):
            return "Kokoro 音色编号无效：\(id)。"
        case .emptyAudio:
            return "Kokoro 没有生成音频。"
        case .invalidAudio:
            return "Kokoro 生成的音频格式无效。"
        }
    }
}

/// 便于播放控制器在单元测试中注入会失败的合成器；正式运行时由 KokoroSpeechEngine 实现。
protocol KokoroSynthesizing: Sendable {
    func synthesize(text: String, speakerID: Int, speed: Double) async throws -> KokoroAudio
    func resetAfterFailure() async
}

/// 负责加载一次 Kokoro 模型，并把一句话离线合成为 24 kHz 浮点音频。
/// 模型和推理都放在 actor 里，避免阻塞主线程；每个合成调用串行执行。
actor KokoroSpeechEngine: KokoroSynthesizing {
    static let shared = KokoroSpeechEngine()

    private struct CacheKey: Hashable {
        let text: String
        let speakerID: Int
        let speed: Float
    }

    private let resourcesDirectory: URL?
    private let threads: Int
    private var tts: SherpaOnnxOfflineTtsWrapper?
    private var didPreload = false
    private var audioCache: [CacheKey: KokoroAudio] = [:]
    private var cacheOrder: [CacheKey] = []
    private let cacheLimit = 4

    /// 官方 Kokoro 示例推荐 4 线程；工程内限制在 1...4。
    init(resourcesDirectory: URL? = nil, threads: Int = 4) {
        self.resourcesDirectory = resourcesDirectory
        self.threads = min(max(threads, 1), 4)
    }

    /// 在 App 启动时后台加载模型并做一次很短的预热，避免第一次点“朗读”才等模型初始化。
    func preload() {
        guard !didPreload else { return }
        guard (try? loadedWrapper()) != nil else { return }
        didPreload = true
    }

    /// 预先合成指定一句，把结果放进短时缓存；用户点播放时可直接命中。
    func prewarm(text: String, speakerID: Int, speed: Double) {
        _ = try? synthesize(text: text, speakerID: speakerID, speed: speed)
    }

    func synthesize(text: String, speakerID: Int, speed: Double) throws -> KokoroAudio {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw KokoroSpeechError.emptyText }

        let spokenText = SpeechTextSanitizer.sanitizeForKokoro(trimmed)
        guard SpeechTextSanitizer.isSpeakable(spokenText) else {
            // 整句没有汉字/字母/数字：不调用 TTS，用约 300ms 静音让播放进度自然跨过。
            return KokoroAudio.silence(duration: 0.3)
        }

        let key = CacheKey(text: spokenText, speakerID: speakerID, speed: Float(speed))
        if let cached = audioCache[key] {
            return cached
        }
        // 用户快速切换音色/页码或退出阅读时，缓存已取消的合成请求，避免旧任务阻塞新任务。
        try Task.checkCancellation()

        let wrapper = try loadedWrapper()
        guard speakerID >= 0, speakerID < Int(wrapper.numSpeakers) else {
            throw KokoroSpeechError.invalidSpeaker(speakerID)
        }

        let generated = wrapper.generate(text: spokenText, sid: speakerID, speed: Float(speed))
        let samples = generated.samples
        guard !samples.isEmpty else { throw KokoroSpeechError.emptyAudio }
        let rate = Int(generated.sampleRate)
        let audio = KokoroAudio(samples: samples, sampleRate: rate > 0 ? rate : 24000)
        guard audio.isValidWAV else { throw KokoroSpeechError.invalidAudio }
        cache(audio, for: key)
        return audio
    }

    /// 合成失败后丢弃当前 tts 实例和缓存；下一次合成会重新加载模型。
    func resetAfterFailure() async {
        tts = nil
        audioCache.removeAll(keepingCapacity: false)
        cacheOrder.removeAll(keepingCapacity: false)
        PlaybackLog.log("kokoro.engine.reset")
    }

    private func cache(_ audio: KokoroAudio, for key: CacheKey) {
        if audioCache[key] == nil {
            if cacheOrder.count >= cacheLimit {
                let oldest = cacheOrder.removeFirst()
                audioCache.removeValue(forKey: oldest)
            }
            cacheOrder.append(key)
        }
        audioCache[key] = audio
    }

    private func loadedWrapper() throws -> SherpaOnnxOfflineTtsWrapper {
        if let tts { return tts }
        guard let directory = resourcesDirectory ?? KokoroResources.directoryURL(),
              KokoroResources.hasRequiredFiles(directory) else {
            throw KokoroSpeechError.missingResources
        }

        func resource(_ name: String) -> String {
            directory.appendingPathComponent(name).path
        }

        guard let modelFileName = KokoroResources.modelFileName(in: directory) else {
            throw KokoroSpeechError.missingResources
        }
        let lexicon = "\(resource("lexicon-us-en.txt")),\(resource("lexicon-zh.txt"))"
        let ruleFsts = "\(resource("date-zh.fst")),\(resource("phone-zh.fst")),\(resource("number-zh.fst"))"
        let kokoro = sherpaOnnxOfflineTtsKokoroModelConfig(
            model: resource(modelFileName),
            voices: resource("voices.bin"),
            tokens: resource("tokens.txt"),
            lexicon: lexicon
        )
        let modelConfig = sherpaOnnxOfflineTtsModelConfig(kokoro: kokoro, numThreads: threads, debug: 0)
        var config = sherpaOnnxOfflineTtsConfig(model: modelConfig, ruleFsts: ruleFsts)
        let wrapper = SherpaOnnxOfflineTtsWrapper(config: &config)
        guard wrapper.tts != nil else {
            throw KokoroSpeechError.initializationFailed
        }
        tts = wrapper
        return wrapper
    }
}
