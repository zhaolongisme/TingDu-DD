import Foundation
import Combine

// MARK: - 文件名工具

enum BookFiles {
    static func title(fromFileName name: String) -> String {
        let base = (name as NSString).lastPathComponent
        let stem = (base as NSString).deletingPathExtension
        let trimmed = stem.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未命名" : trimmed
    }

    static func safeFileName(_ raw: String) -> String {
        var base = (raw as NSString).lastPathComponent
        base = base
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "\u{0}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if base.isEmpty { base = "未命名" }
        if (base as NSString).pathExtension.lowercased() != "txt" {
            base += ".txt"
        }
        if base.hasPrefix(".") {
            base = "_" + String(base.dropFirst())
        }
        if base.count > 120 {
            let stem = (base as NSString).deletingPathExtension
            base = String(stem.prefix(116)) + ".txt"
        }
        return base
    }

    static func uniqueFileName(for raw: String, in directory: URL, fm: FileManager = .default) -> String {
        let safe = safeFileName(raw)
        let nsName = safe as NSString
        let stem = nsName.deletingPathExtension
        let ext = nsName.pathExtension
        var candidate = safe
        var counter = 2
        while fm.fileExists(atPath: directory.appendingPathComponent(candidate).path) {
            candidate = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
            counter += 1
        }
        return candidate
    }
}

// MARK: - 后台导入/扫描

/// 用 actor 串行执行文件复制、解码和解析，避免主线程卡顿，也避免同名文件并发冲突。
actor BookFileWorker {
    func importFile(from sourceURL: URL, preferredName: String, into booksDirectory: URL) throws -> Book {
        let fm = FileManager.default
        let destName = BookFiles.uniqueFileName(for: preferredName, in: booksDirectory, fm: fm)
        let destURL = booksDirectory.appendingPathComponent(destName)
        try fm.copyItem(at: sourceURL, to: destURL)
        do {
            let data = try Data(contentsOf: destURL)
            return try Self.makeBook(
                data: data,
                title: BookFiles.title(fromFileName: preferredName),
                fileName: destName
            )
        } catch {
            try? fm.removeItem(at: destURL)
            throw error
        }
    }

    func inspectExistingFile(at url: URL) throws -> Book {
        let data = try Data(contentsOf: url)
        return try Self.makeBook(
            data: data,
            title: BookFiles.title(fromFileName: url.lastPathComponent),
            fileName: url.lastPathComponent
        )
    }

    private static func makeBook(data: Data, title: String, fileName: String) throws -> Book {
        guard !data.isEmpty else { throw TextCodecError.emptyFile }
        let decoded = try TextCodec.decode(data: data)
        let characterCount = (decoded.text as NSString).length
        let chapters = NovelParser.parseChapters(text: decoded.text)
        let now = Date()
        return Book(
            id: UUID(),
            title: title,
            fileName: fileName,
            fileSize: data.count,
            addedAt: now,
            encodingName: decoded.encodingName,
            charCount: characterCount,
            chapters: chapters,
            lastOffset: 0,
            lastChapterIndex: 0,
            lastReadAt: now,
            finished: false
        )
    }
}

// MARK: - 书库

@MainActor
final class BookStore: ObservableObject {
    @Published private(set) var books: [Book] = []

    /// 小说文件保存目录：Documents/Books。开启文件共享后，Files App 里也能直接放进 TXT。
    let booksDirectory: URL
    /// App 的 Documents 根目录；Finder/文件共享直接放到根目录的 TXT 也会被收进书库。
    private let documentsDirectory: URL

    private let indexURL: URL
    private let worker = BookFileWorker()
    private var saveTask: Task<Void, Never>?
    private var isScanning = false

    init(
        documentsDirectory: URL? = nil,
        applicationSupportDirectory: URL? = nil
    ) {
        let fm = FileManager.default
        let documents = documentsDirectory
            ?? fm.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        self.documentsDirectory = documents
        try? fm.createDirectory(at: documents, withIntermediateDirectories: true)
        let books = documents.appendingPathComponent("Books", isDirectory: true)
        try? fm.createDirectory(at: books, withIntermediateDirectories: true)
        self.booksDirectory = books

        let applicationSupport = applicationSupportDirectory
            ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        let supportDirectory = applicationSupport.appendingPathComponent("TingDu", isDirectory: true)
        try? fm.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        self.indexURL = supportDirectory.appendingPathComponent("library.json", isDirectory: false)

        loadIndex()
        removeMissingFiles()

        Task { await self.scanNewFiles() }
    }

    // MARK: 查询

    func fileURL(for book: Book) -> URL {
        booksDirectory.appendingPathComponent(book.fileName)
    }

    // MARK: 导入

    @discardableResult
    func importFile(_ sourceURL: URL, preferredName: String? = nil) async throws -> Book {
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }

        let name = preferredName ?? sourceURL.lastPathComponent
        let book = try await worker.importFile(from: sourceURL, preferredName: name, into: booksDirectory)

        // 启动时的后台扫描可能已经把刚复制进 Books 的同一文件登记了。
        // 用文件名判重，避免同一本书出现两条记录。
        if let existing = books.first(where: { $0.fileName == book.fileName }) {
            return existing
        }

        books.append(book)
        sortBooks()
        saveNow()
        return book
    }

    /// 扫描 Documents 根目录和 Books 目录里通过 Files / 隔空投送 / 文件共享放进来、但还没登记进书库的 TXT。
    func scanNewFiles() async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }

        let fm = FileManager.default
        // Finder 文件共享或 Files App 直接放在 App 根目录的 TXT：先挪进 Books，再走统一扫描。
        let rootURLs = (try? fm.contentsOfDirectory(
            at: documentsDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        for url in rootURLs where url.pathExtension.lowercased() == "txt" {
            let destinationName = BookFiles.uniqueFileName(for: url.lastPathComponent, in: booksDirectory, fm: fm)
            let destination = booksDirectory.appendingPathComponent(destinationName)
            try? fm.moveItem(at: url, to: destination)
        }

        let directory = booksDirectory
        let urls = (try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        let knownNames = Set(books.map(\.fileName))
        let candidates = urls.filter {
            $0.pathExtension.lowercased() == "txt" && !knownNames.contains($0.lastPathComponent)
        }
        guard !candidates.isEmpty else { return }

        var added = false
        for url in candidates {
            do {
                let book = try await worker.inspectExistingFile(at: url)
                if !books.contains(where: { $0.fileName == book.fileName }) {
                    books.append(book)
                    added = true
                }
            } catch {
                // 空文件、损坏文件或正在被写入的文件：留着下次扫描再试。
                continue
            }
        }
        if added {
            sortBooks()
            saveNow()
        }
    }

    func delete(_ book: Book) {
        let url = fileURL(for: book)
        try? FileManager.default.removeItem(at: url)
        books.removeAll { $0.id == book.id }
        saveNow()
    }

    // MARK: 阅读状态

    func markOpened(bookID: UUID) {
        guard let index = books.firstIndex(where: { $0.id == bookID }) else { return }
        books[index].lastReadAt = Date()
        sortBooks()
        scheduleSave()
    }

    func updateMetadata(bookID: UUID, chapters: [Chapter], charCount: Int, encodingName: String) {
        guard let index = books.firstIndex(where: { $0.id == bookID }) else { return }
        var changed = false
        if books[index].chapters != chapters {
            books[index].chapters = chapters
            changed = true
        }
        if books[index].charCount != charCount {
            books[index].charCount = charCount
            books[index].lastOffset = min(books[index].lastOffset, charCount)
            changed = true
        }
        if books[index].encodingName != encodingName {
            books[index].encodingName = encodingName
            changed = true
        }
        if changed {
            scheduleSave()
        }
    }

    func updateProgress(bookID: UUID, offset: Int, chapterIndex: Int, finished: Bool? = nil) {
        guard let index = books.firstIndex(where: { $0.id == bookID }) else { return }
        let maxLength = max(books[index].charCount, 0)
        books[index].lastOffset = maxLength > 0 ? min(max(offset, 0), maxLength) : 0
        books[index].lastChapterIndex = max(0, chapterIndex)
        books[index].lastReadAt = Date()
        if let finished {
            books[index].finished = finished
        }
        scheduleSave()
    }

    // MARK: 持久化

    func flush() {
        saveNow()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: 600_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.writeIndex()
            self?.saveTask = nil
        }
    }

    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        writeIndex()
    }

    private func writeIndex() {
        do {
            let data = try JSONEncoder().encode(books)
            try data.write(to: indexURL, options: .atomic)
        } catch {
            print("保存书库失败：\(error)")
        }
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([Book].self, from: data) else {
            return
        }
        books = decoded
    }

    private func removeMissingFiles() {
        let fm = FileManager.default
        let existing = books.filter { fm.fileExists(atPath: fileURL(for: $0).path) }
        if existing.count != books.count {
            books = existing
            saveNow()
        }
    }

    private func sortBooks() {
        books.sort { $0.lastReadAt > $1.lastReadAt }
    }
}
