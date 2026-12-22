import SwiftUI
import UniformTypeIdentifiers

struct BookshelfView: View {
    @EnvironmentObject private var store: BookStore
    @Environment(\.scenePhase) private var scenePhase

    @State private var showImporter = false
    @State private var showUpload = false
    @State private var alertMessage: String?
    @State private var pendingDelete: Book?

    var body: some View {
        NavigationStack {
            Group {
                if store.books.isEmpty {
                    emptyState
                } else {
                    bookList
                }
            }
            .navigationTitle("听读")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showImporter = true
                    } label: {
                        Image(systemName: "folder.badge.plus")
                    }
                    .accessibilityLabel("从文件导入")

                    Button {
                        showUpload = true
                    } label: {
                        Image(systemName: "wifi")
                    }
                    .accessibilityLabel("电脑上传")
                }
            }
            .sheet(isPresented: $showUpload) {
                UploadSheetView(store: store)
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.plainText],
                allowsMultipleSelection: true
            ) { result in
                handleFileImport(result)
            }
            .confirmationDialog(
                deleteTitle,
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("删除", role: .destructive) {
                    if let book = pendingDelete {
                        store.delete(book)
                    }
                    pendingDelete = nil
                }
                Button("取消", role: .cancel) {
                    pendingDelete = nil
                }
            } message: {
                Text("会同时删除书籍文件和朗读进度，无法恢复。")
            }
            .alert(
                "提示",
                isPresented: Binding(
                    get: { alertMessage != nil },
                    set: { if !$0 { alertMessage = nil } }
                )
            ) {
                Button("好", role: .cancel) {
                    alertMessage = nil
                }
            } message: {
                Text(alertMessage ?? "")
            }
            .onOpenURL { url in
                handleIncomingFile(url)
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    Task { await store.scanNewFiles() }
                } else if newPhase == .background {
                    store.saveNow()
                }
            }
        }
    }

    private var deleteTitle: String {
        if let book = pendingDelete {
            return "删除《\(book.title)》？"
        }
        return "删除这本书？"
    }

    // MARK: - 书架列表

    private var bookList: some View {
        List {
            ForEach(store.books) { book in
                NavigationLink {
                    ReaderView(book: book, store: store)
                } label: {
                    BookRow(book: book)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        pendingDelete = book
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable {
            await store.scanNewFiles()
        }
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            Image(systemName: "books.vertical.fill")
                .font(.system(size: 56))
                .foregroundStyle(Color.accentColor)
                .padding(.bottom, 4)

            Text("书架还是空的")
                .font(.title2.bold())

            Text("把 TXT 小说传到手机上就能开始听读：\n可以用电脑浏览器在同一 Wi-Fi 下上传，也可以用文件 App 或隔空投送导入。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(4)

            VStack(spacing: 12) {
                Button {
                    showUpload = true
                } label: {
                    Label("电脑上传", systemImage: "wifi")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    showImporter = true
                } label: {
                    Label("从文件导入", systemImage: "folder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)
            .frame(maxWidth: 280)
            .padding(.top, 8)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
    }

    // MARK: - 导入

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard !urls.isEmpty else { return }
            Task {
                var failures: [String] = []
                for url in urls {
                    do {
                        _ = try await store.importFile(url)
                    } catch {
                        failures.append("《\(url.lastPathComponent)》：\(error.localizedDescription)")
                    }
                }
                if !failures.isEmpty {
                    alertMessage = "以下文件导入失败：\n" + failures.joined(separator: "\n")
                }
            }
        case .failure(let error):
            alertMessage = "选择文件失败：\(error.localizedDescription)"
        }
    }

    private func handleIncomingFile(_ url: URL) {
        guard url.isFileURL else { return }
        Task {
            do {
                _ = try await store.importFile(url)
                if url.path.contains("/Inbox/") {
                    try? FileManager.default.removeItem(at: url)
                }
            } catch {
                alertMessage = "打开文件失败：\(error.localizedDescription)"
            }
        }
    }
}

private struct BookRow: View {
    let book: Book

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.accentColor.opacity(0.14))
                Image(systemName: "text.book.closed.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
            }
            .frame(width: 46, height: 60)

            VStack(alignment: .leading, spacing: 6) {
                Text(book.title)
                    .font(.headline)
                    .lineLimit(2)

                Text(book.statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ProgressView(value: book.progress)
                    .tint(.accentColor)

                HStack {
                    Text("\(Int((book.progress * 100).rounded()))%")
                    Spacer()
                    Text("\(max(book.chapters.count, 1)) 章")
                }
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}
