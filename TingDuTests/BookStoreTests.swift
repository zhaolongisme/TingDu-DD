import XCTest
@testable import TingDu

@MainActor
final class BookStoreTests: XCTestCase {
    private struct Environment {
        let root: URL
        let documents: URL
        let support: URL
        let store: BookStore
    }

    private func makeEnvironment() throws -> Environment {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("TingDuTests-\(UUID().uuidString)", isDirectory: true)
        let documents = root.appendingPathComponent("Documents", isDirectory: true)
        let support = root.appendingPathComponent("Support", isDirectory: true)
        try fm.createDirectory(at: documents, withIntermediateDirectories: true)
        try fm.createDirectory(at: support, withIntermediateDirectories: true)
        let store = BookStore(documentsDirectory: documents, applicationSupportDirectory: support)
        return Environment(root: root, documents: documents, support: support, store: store)
    }

    private func cleanUp(_ environment: Environment) {
        try? FileManager.default.removeItem(at: environment.root)
    }

    func testImportAndProgressSurviveReload() async throws {
        let environment = try makeEnvironment()
        defer { cleanUp(environment) }

        let source = environment.root.appendingPathComponent("测试小说.txt")
        let text = "第一章 开端\n\n第一句话。第二句话。\n\n第二章 转折\n\n第三句话。"
        try text.write(to: source, atomically: true, encoding: .utf8)

        let imported = try await environment.store.importFile(source, preferredName: "测试小说.txt")

        XCTAssertEqual(imported.title, "测试小说")
        XCTAssertEqual(imported.chapters.map(\.title), ["第一章 开端", "第二章 转折"])
        XCTAssertGreaterThan(imported.charCount, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: environment.store.fileURL(for: imported).path))

        let offset = imported.chapters[1].start
        environment.store.updateProgress(
            bookID: imported.id,
            offset: offset,
            chapterIndex: 1,
            finished: false
        )
        environment.store.saveNow()

        let reloaded = BookStore(
            documentsDirectory: environment.documents,
            applicationSupportDirectory: environment.support
        )
        let matches = reloaded.books.filter { $0.fileName == imported.fileName }

        XCTAssertEqual(matches.count, 1)
        let saved = try XCTUnwrap(matches.first)
        XCTAssertEqual(saved.lastOffset, offset)
        XCTAssertEqual(saved.lastChapterIndex, 1)
        XCTAssertFalse(saved.finished)
        XCTAssertEqual(saved.chapters, imported.chapters)
    }

    func testUpdateProgressClampsOffset() async throws {
        let environment = try makeEnvironment()
        defer { cleanUp(environment) }

        let source = environment.root.appendingPathComponent("边界测试.txt")
        try "第一章\n\n内容。".write(to: source, atomically: true, encoding: .utf8)

        let book = try await environment.store.importFile(source, preferredName: "边界测试.txt")
        environment.store.updateProgress(
            bookID: book.id,
            offset: 999_999,
            chapterIndex: -3,
            finished: true
        )

        let updated = try XCTUnwrap(environment.store.books.first(where: { $0.id == book.id }))
        XCTAssertEqual(updated.lastOffset, updated.charCount)
        XCTAssertEqual(updated.lastChapterIndex, 0)
        XCTAssertTrue(updated.finished)
    }

    func testScanMovesRootTXTIntoBooksWithoutDuplicates() async throws {
        let environment = try makeEnvironment()
        defer { cleanUp(environment) }

        let fm = FileManager.default
        let rootFile = environment.documents.appendingPathComponent("根目录小说.txt")
        try "第一章 根目录\n\n正文。".write(to: rootFile, atomically: true, encoding: .utf8)

        var found = false
        for _ in 0..<40 {
            await environment.store.scanNewFiles()
            if environment.store.books.contains(where: { $0.title == "根目录小说" }) {
                found = true
                break
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }

        XCTAssertTrue(found, "放在 Documents 根目录的 TXT 应被扫描进书库")
        XCTAssertFalse(fm.fileExists(atPath: rootFile.path))
        let moved = environment.documents.appendingPathComponent("Books/根目录小说.txt")
        XCTAssertTrue(fm.fileExists(atPath: moved.path))

        await environment.store.scanNewFiles()
        XCTAssertEqual(environment.store.books.filter { $0.fileName == "根目录小说.txt" }.count, 1)
    }
}
