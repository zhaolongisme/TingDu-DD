import SwiftUI

struct ReaderView: View {
    let book: Book
    let store: BookStore

    @StateObject private var model: ReaderModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSettings = false
    @State private var showChapters = false

    init(book: Book, store: BookStore) {
        self.book = book
        self.store = store
        _model = StateObject(wrappedValue: ReaderModel(book: book, store: store))
    }

    var body: some View {
        ZStack {
            Color(.systemBackground)
                .ignoresSafeArea()
            content
        }
        .navigationTitle(book.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showChapters = true
                } label: {
                    Image(systemName: "list.bullet")
                }
                .accessibilityLabel("目录")

                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .accessibilityLabel("朗读设置")
            }
        }
        .task {
            await model.load()
        }
        .onDisappear {
            model.shutdown()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background {
                model.handleAppDidEnterBackground()
            } else if newPhase == .active {
                model.handleAppDidBecomeActive()
            }
        }
        .sheet(isPresented: $showSettings) {
            VoiceSettingsView(model: model)
        }
        .sheet(isPresented: $showChapters) {
            ChapterListView(model: model)
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.isReady {
            readingContent
        } else if let error = model.loadError {
            errorContent(error)
        } else {
            ProgressView("正在打开…")
                .controlSize(.large)
        }
    }

    private var readingContent: some View {
        VStack(spacing: 0) {
            if let warning = model.audioWarning {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(warning)
                        .lineLimit(2)
                    Spacer()
                }
                .font(.caption)
                .foregroundStyle(.orange)
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.1))
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(model.currentChapterTitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    if model.pageText.isEmpty {
                        Text("（本章没有可朗读的内容）")
                            .foregroundStyle(.secondary)
                            .padding(.top, 48)
                    } else {
                        Text(attributedPage)
                            .font(.system(size: 18))
                            .lineSpacing(8)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .id(pageIdentity)
            .scrollIndicators(.hidden)

            if model.finished && !model.isPlaying {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                    Text("已读完，按播放可从开头重听")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)
            }

            controls
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack {
                Button {
                    model.goToPreviousPage()
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 44, height: 36)
                }
                .disabled(!model.canGoPreviousPage)
                .accessibilityLabel("上一页")

                Spacer()

                Text(model.pageLabel)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    model.goToNextPage()
                } label: {
                    Image(systemName: "chevron.right")
                        .frame(width: 44, height: 36)
                }
                .disabled(!model.canGoNextPage)
                .accessibilityLabel("下一页")
            }
            .padding(.horizontal, 14)

            HStack(spacing: 10) {
                Text("进度")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ProgressView(value: model.progress)
                    .tint(.accentColor)
                Text(model.progressPercentText)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 38, alignment: .trailing)
            }
            .padding(.horizontal, 22)

            HStack(spacing: 44) {
                Button {
                    model.goToPreviousChapter()
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "backward.end.fill")
                        Text("上一章")
                            .font(.caption2)
                    }
                    .frame(minWidth: 54)
                }
                .disabled(!model.canGoPreviousChapter)
                .accessibilityLabel("上一章")

                Button {
                    model.togglePlayPause()
                } label: {
                    Image(systemName: model.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 60))
                        .foregroundStyle(Color.accentColor)
                }
                .disabled(!model.canPlay)
                .accessibilityLabel(model.isPlaying ? "暂停朗读" : "开始朗读")

                Button {
                    model.goToNextChapter()
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "forward.end.fill")
                        Text("下一章")
                            .font(.caption2)
                    }
                    .frame(minWidth: 54)
                }
                .disabled(!model.canGoNextChapter)
                .accessibilityLabel("下一章")
            }
            .padding(.top, 2)
        }
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(.ultraThinMaterial)
    }

    private func errorContent(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 42))
                .foregroundStyle(.orange)
            Text("无法打开这本书")
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
            Button("重试") {
                Task { await model.load() }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(28)
    }

    private var pageIdentity: String {
        "\(model.currentChapterIndex)-\(model.currentPageIndex)"
    }

    private var attributedPage: AttributedString {
        let page = model.pageText
        let nsPage = page as NSString
        guard let highlight = model.highlightLocalRange,
              highlight.length > 0,
              highlight.location >= 0,
              highlight.location + highlight.length <= nsPage.length else {
            return AttributedString(page)
        }

        var result = AttributedString(nsPage.substring(to: highlight.location))
        var selected = AttributedString(nsPage.substring(with: highlight))
        selected.backgroundColor = Color.accentColor.opacity(0.22)
        result += selected
        result += AttributedString(nsPage.substring(from: highlight.location + highlight.length))
        return result
    }
}
