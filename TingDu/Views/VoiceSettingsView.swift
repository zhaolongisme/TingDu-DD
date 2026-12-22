import SwiftUI

struct VoiceSettingsView: View {
    // 故意不观测 ReaderModel：朗读时模型每句都会刷新进度，如果这里跟着刷新，
    // 打开/滚动设置列表会持续重算，真机上表现为明显卡顿。这里只在打开时取一份快照。
    let model: ReaderModel
    @Environment(\.dismiss) private var dismiss
    @State private var draftSpeed: Double
    @State private var currentSpeed: Double
    @State private var selectedVoiceID: String?
    @State private var kokoroVoices: [SpeechVoice]
    @State private var systemVoices: [SpeechVoice]

    init(model: ReaderModel) {
        self.model = model
        let voices = model.availableVoices
        _kokoroVoices = State(initialValue: voices.filter { $0.engine == .kokoro })
        _systemVoices = State(initialValue: voices.filter { $0.engine == .system })
        _draftSpeed = State(initialValue: model.speed)
        _currentSpeed = State(initialValue: model.speed)
        _selectedVoiceID = State(initialValue: model.activeVoiceID)
    }

    var body: some View {
        NavigationStack {
            List {
                if !kokoroVoices.isEmpty {
                    Section {
                        ForEach(kokoroVoices) { voice in
                            voiceRow(voice)
                        }
                    } header: {
                        Text("内置 Kokoro 语音")
                    } footer: {
                        Text("完全离线合成，不需要联网。App 启动时会在后台准备模型；共 \(kokoroVoices.count) 个中文音色。Kokoro 合成较耗电，长时间朗读如手机发热，可改用系统语音。")
                    }
                }

                Section {
                    if systemVoices.isEmpty {
                        Text("没有检测到中文系统语音。请到 iPhone 的“设置 > 辅助功能 > 朗读内容 > 声音”里下载中文语音。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(systemVoices) { voice in
                            voiceRow(voice)
                        }
                    }
                } header: {
                    Text("系统语音")
                } footer: {
                    Text("iPhone 自带的离线语音，不需要联网。")
                }

                Section {
                    HStack(spacing: 12) {
                        Text("慢")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(value: $draftSpeed, in: 0.5...1.8, step: 0.05)
                            .tint(.accentColor)
                        Text("快")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    HStack {
                        Text(String(format: "本次设置：%.2fx", draftSpeed))
                        Spacer()
                        Text(String(format: "当前生效：%.2fx", currentSpeed))
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption)
                    .monospacedDigit()

                    Button("应用语速") {
                        model.setSpeed(draftSpeed)
                        currentSpeed = model.speed
                    }
                    .disabled(abs(draftSpeed - currentSpeed) < 0.005)
                } header: {
                    Text("语速")
                } footer: {
                    Text("调整语速会从当前句重新开始朗读。")
                }
            }
            .navigationTitle("朗读设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        if abs(draftSpeed - model.speed) > 0.005 {
                            model.setSpeed(draftSpeed)
                        }
                        dismiss()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func voiceRow(_ voice: SpeechVoice) -> some View {
        Button {
            model.selectVoice(voice)
            selectedVoiceID = model.activeVoiceID
        } label: {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(voice.name)
                        .foregroundStyle(.primary)
                    Text(voice.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if voice.id == selectedVoiceID {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
