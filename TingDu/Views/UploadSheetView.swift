import SwiftUI
import UIKit

struct UploadSheetView: View {
    @StateObject private var model: LANUploadModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var copied = false

    init(store: BookStore) {
        _model = StateObject(wrappedValue: LANUploadModel(importFile: { url, name in
            _ = try await store.importFile(url, preferredName: name)
        }))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    serverCard
                    instructionCard
                    if !model.uploads.isEmpty {
                        uploadCard
                    }
                }
                .padding(18)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("电脑上传")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
        }
        .onAppear {
            model.start()
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            model.stop()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                model.start()
            } else if newPhase == .background {
                model.stop()
            }
        }
    }

    // MARK: - 头部

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("从电脑上传小说")
                .font(.title2.bold())
            Text("同一 Wi-Fi 下，用电脑浏览器把 TXT 传到手机，自动识别编码、章节和断点。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineSpacing(3)
        }
    }

    // MARK: - 服务地址

    private var serverCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .foregroundStyle(Color.accentColor)
                Text("局域网服务")
                    .font(.headline)
                Spacer()
                Text(serverStatusText)
                    .font(.caption)
                    .foregroundStyle(serverStatusColor)
            }

            Divider()

            if let primary = model.primaryURL {
                VStack(spacing: 12) {
                    QRCodeView(text: primary)
                        .frame(width: 188, height: 188)
                        .padding(10)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(Color.black.opacity(0.06), lineWidth: 1)
                        )

                    Text(primary)
                        .font(.system(size: 17, weight: .semibold, design: .monospaced))
                        .textSelection(.enabled)
                        .multilineTextAlignment(.center)

                    Button {
                        copy(primary)
                    } label: {
                        Label(copied ? "已复制" : "复制地址", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity)
            } else if model.isRunning {
                VStack(spacing: 8) {
                    Image(systemName: "wifi.slash")
                        .font(.system(size: 34))
                        .foregroundStyle(.secondary)
                    Text("没有检测到 Wi-Fi 地址")
                        .font(.headline)
                    Text("请把 iPhone 连到和电脑相同的 Wi-Fi，然后点下面的按钮刷新。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            } else if let error = model.errorMessage {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 32))
                        .foregroundStyle(.orange)
                    Text("局域网服务启动失败")
                        .font(.headline)
                    Text(error)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            } else {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("正在启动局域网服务…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            }

            if model.isRunning && !model.extraURLs.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("其他可用地址")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(model.extraURLs, id: \.self) { url in
                        Text(url)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }

            HStack {
                Button {
                    if model.isRunning {
                        model.refreshAddresses()
                    } else {
                        model.start()
                    }
                } label: {
                    Label(model.isRunning ? "刷新地址" : "重试启动", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)

                Spacer()

                if model.isRunning {
                    Text("端口 \(String(model.port))")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var serverStatusText: String {
        if model.isRunning {
            return model.primaryURL == nil ? "等待 Wi-Fi" : "已启动"
        }
        if model.errorMessage != nil {
            return "未启动"
        }
        return "启动中"
    }

    private var serverStatusColor: Color {
        if model.isRunning {
            return model.primaryURL == nil ? .orange : .green
        }
        if model.errorMessage != nil {
            return .red
        }
        return .secondary
    }

    // MARK: - 使用说明

    private var instructionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("使用步骤")
                .font(.headline)

            step(1, "把 iPhone 和电脑连到同一个 Wi-Fi。")
            step(2, "在电脑浏览器打开上面的地址，或直接扫描二维码。")
            step(3, "选择 .txt 文件上传，完成后回到书架打开。")

            Divider()

            Label("上传时请保持本页面在前台；切到后台后服务会暂停。", systemImage: "exclamationmark.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Label("首次使用会请求“本地网络”权限，请选择“允许”。", systemImage: "wifi")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Label("只接受 .txt 文件，单个不超过 100 MB；无密码保护，请只在信任的局域网内使用。", systemImage: "lock.open")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(String(number))
                .font(.caption.bold())
                .foregroundStyle(Color.accentColor)
                .frame(width: 22, height: 22)
                .background(Color.accentColor.opacity(0.14), in: Circle())
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 上传记录

    private var uploadCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("上传记录")
                .font(.headline)

            ForEach(model.uploads) { item in
                HStack(alignment: .top, spacing: 10) {
                    uploadStatusIcon(item.status)
                        .frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.subheadline)
                            .lineLimit(1)
                        Text(uploadStatusText(item.status))
                            .font(.caption)
                            .foregroundStyle(uploadStatusColor(item.status))
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder
    private func uploadStatusIcon(_ status: LANUploadModel.UploadItem.Status) -> some View {
        switch status {
        case .importing:
            ProgressView()
                .controlSize(.small)
        case .success:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failure:
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.red)
        }
    }

    private func uploadStatusText(_ status: LANUploadModel.UploadItem.Status) -> String {
        switch status {
        case .importing:
            return "正在导入"
        case .success:
            return "已加入书架"
        case .failure(let message):
            return "失败：\(message)"
        }
    }

    private func uploadStatusColor(_ status: LANUploadModel.UploadItem.Status) -> Color {
        switch status {
        case .importing:
            return .secondary
        case .success:
            return .green
        case .failure:
            return .red
        }
    }

    private var cardBackground: Color {
        Color(uiColor: .secondarySystemGroupedBackground)
    }

    private func copy(_ text: String) {
        UIPasteboard.general.string = text
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            copied = false
        }
    }
}
