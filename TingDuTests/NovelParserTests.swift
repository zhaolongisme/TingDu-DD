import XCTest
@testable import TingDu

final class NovelParserTests: XCTestCase {
    func testParseChaptersWithPrefixAndTitles() {
        let text = "简介\n\n第一章 初识\n这是第一章。\n\n第二章 再会\n这是第二章。\n"
        let chapters = NovelParser.parseChapters(text: text)

        XCTAssertEqual(chapters.map(\.title), ["前言", "第一章 初识", "第二章 再会"])
        let nsText = text as NSString
        XCTAssertEqual(
            nsText.substring(with: NSRange(location: chapters[1].start, length: chapters[1].end - chapters[1].start)).hasPrefix("第一章 初识"),
            true
        )
        XCTAssertEqual(chapters.last?.end, nsText.length)
    }

    func testFallbackToSingleChapter() {
        let text = "这里没有章节标题。\n只有正文。"
        let chapters = NovelParser.parseChapters(text: text)

        XCTAssertEqual(chapters.count, 1)
        XCTAssertEqual(chapters[0].title, "正文")
        XCTAssertEqual(chapters[0].start, 0)
        XCTAssertEqual(chapters[0].end, (text as NSString).length)
    }

    func testChapterIndexForOffsets() {
        let text = "第一章 开始\n甲。\n第二章 后来\n乙。"
        let chapters = NovelParser.parseChapters(text: text)
        let secondStart = (text as NSString).range(of: "第二章").location

        XCTAssertEqual(NovelParser.chapterIndex(for: 0, in: chapters), 0)
        XCTAssertEqual(NovelParser.chapterIndex(for: secondStart, in: chapters), 1)
        XCTAssertEqual(NovelParser.chapterIndex(for: (text as NSString).length, in: chapters), 1)
    }

    func testSentencesKeepPunctuationAndQuotes() {
        let text = "第一句。第二句！第三句？\n\n“对话。”后面还有。"
        let nsText = text as NSString
        let sentences = NovelParser.sentences(in: nsText, range: NSRange(location: 0, length: nsText.length))

        XCTAssertEqual(
            sentences.map { nsText.substring(with: $0) },
            ["第一句。", "第二句！", "第三句？", "“对话。”", "后面还有。"]
        )
    }

    func testSentenceIndexMapsWhitespaceToNextSentence() {
        let text = "甲。\n乙。"
        let nsText = text as NSString
        let sentences = NovelParser.sentences(in: nsText, range: NSRange(location: 0, length: nsText.length))

        XCTAssertEqual(sentences.count, 2)
        XCTAssertEqual(NovelParser.sentenceIndex(for: 0, in: sentences), 0)
        XCTAssertEqual(NovelParser.sentenceIndex(for: 2, in: sentences), 1)
        XCTAssertEqual(NovelParser.sentenceIndex(for: 999, in: sentences), 1)
    }

    func testLongSentenceSplitsAtSoftBreak() {
        let text = String(repeating: "字", count: 200) + "，" + String(repeating: "词", count: 200) + "。"
        let nsText = text as NSString
        let sentences = NovelParser.sentences(in: nsText, range: NSRange(location: 0, length: nsText.length))

        XCTAssertGreaterThanOrEqual(sentences.count, 2)
        for sentence in sentences {
            XCTAssertGreaterThan(sentence.length, 0)
            XCTAssertLessThanOrEqual(sentence.length, 301)
            XCTAssertFalse(nsText.substring(with: sentence).hasSuffix("\n"))
        }
    }

    func testPagination() {
        let text = "一。二。三。四。五。六。七。"
        let nsText = text as NSString
        let sentences = NovelParser.sentences(in: nsText, range: NSRange(location: 0, length: nsText.length))
        let pages = NovelParser.pages(for: sentences, maxChars: 4)

        XCTAssertEqual(pages.map(\.sentenceRange), [0..<2, 2..<4, 4..<6, 6..<7])
        XCTAssertEqual(pages.map(\.charRange.length), [4, 4, 4, 2])
        XCTAssertEqual(pages[0].charRange.location, 0)
        XCTAssertEqual(pages[3].charRange.location + pages[3].charRange.length, nsText.length)
        XCTAssertEqual(NovelParser.pageIndex(forSentence: 5, in: pages), 2)
    }

    func testDefaultPageSizeFitsPhoneScreen() {
        let text = String(repeating: "字", count: 100) + "。" + String(repeating: "词", count: 100) + "。" + String(repeating: "文", count: 100) + "。"
        let nsText = text as NSString
        let sentences = NovelParser.sentences(in: nsText, range: NSRange(location: 0, length: nsText.length))
        let pages = NovelParser.pages(for: sentences)

        XCTAssertEqual(pages.count, 2)
        XCTAssertLessThanOrEqual(pages[0].charRange.length, 280)
        XCTAssertTrue(pages[0].sentenceRange.contains(0))
    }
}
