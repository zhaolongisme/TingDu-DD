import Foundation
import AVFoundation

/// 朗读设置里统一展示的系统语音和本地 Kokoro 语音。
struct SpeechVoice: Identifiable, Hashable {
    enum Engine: Hashable {
        case system
        case kokoro
    }

    let id: String
    let name: String
    let subtitle: String
    let engine: Engine
    let speakerID: Int?
    let systemVoiceIdentifier: String?

    static func == (lhs: SpeechVoice, rhs: SpeechVoice) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    /// kokoro-multi-lang-v1_0 的中文音色（45–52）。
    static let kokoroVoices: [SpeechVoice] = [
        SpeechVoice(id: "kokoro:45", name: "小北", subtitle: "内置 Kokoro · 中文女声（音色 45）", engine: .kokoro, speakerID: 45, systemVoiceIdentifier: nil),
        SpeechVoice(id: "kokoro:46", name: "小妮", subtitle: "内置 Kokoro · 中文女声（音色 46）", engine: .kokoro, speakerID: 46, systemVoiceIdentifier: nil),
        SpeechVoice(id: "kokoro:47", name: "晓晓", subtitle: "内置 Kokoro · 中文女声（音色 47）", engine: .kokoro, speakerID: 47, systemVoiceIdentifier: nil),
        SpeechVoice(id: "kokoro:48", name: "小艺", subtitle: "内置 Kokoro · 中文女声（音色 48）", engine: .kokoro, speakerID: 48, systemVoiceIdentifier: nil),
        SpeechVoice(id: "kokoro:49", name: "云健", subtitle: "内置 Kokoro · 中文男声（音色 49）", engine: .kokoro, speakerID: 49, systemVoiceIdentifier: nil),
        SpeechVoice(id: "kokoro:50", name: "云希", subtitle: "内置 Kokoro · 中文男声（音色 50）", engine: .kokoro, speakerID: 50, systemVoiceIdentifier: nil),
        SpeechVoice(id: "kokoro:51", name: "云夏", subtitle: "内置 Kokoro · 中文男声（音色 51）", engine: .kokoro, speakerID: 51, systemVoiceIdentifier: nil),
        SpeechVoice(id: "kokoro:52", name: "云扬", subtitle: "内置 Kokoro · 中文男声（音色 52）", engine: .kokoro, speakerID: 52, systemVoiceIdentifier: nil)
    ]

    static func system(_ voice: AVSpeechSynthesisVoice, subtitle: String) -> SpeechVoice {
        SpeechVoice(
            id: voice.identifier,
            name: voice.name,
            subtitle: subtitle,
            engine: .system,
            speakerID: nil,
            systemVoiceIdentifier: voice.identifier
        )
    }

    var isKokoro: Bool { engine == .kokoro }
}
