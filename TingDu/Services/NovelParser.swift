import Foundation

/// 阅读器的一页。页边界一定落在句子边界上，避免一页中间出现半句话。
struct PageInfo: Hashable, Sendable {
    /// 本页包含的句子下标范围（半开区间）
    let sentenceRange: Range<Int>
    /// 本页文本在整本书字符串中的范围（UTF-16）
    let charRange: NSRange
}

enum NovelParser {
    private static let chapterExpression: NSRegularExpression = {
        let pattern = #"(?m)^[ \t　]{0,4}(第[0-9０-９零〇一二三四五六七八九十百千万两]+[章回节卷集部篇][^\n]{0,40}|序章|序言|楔子|引子|尾声|后记|番外[^\n]{0,40})[ \t　]*$"#
        return try! NSRegularExpression(pattern: pattern)
    }()

    // MARK: - 章节

    static func parseChapters(text: String) -> [Chapter] {
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        let matches = chapterExpression.matches(in: text, options: [], range: fullRange)

        guard !matches.isEmpty else {
            return [Chapter(title: "正文", start: 0, end: nsText.length)]
        }

        var chapters: [Chapter] = []

        if let first = matches.first, first.range.location > 0 {
            let prefix = nsText
                .substring(with: NSRange(location: 0, length: first.range.location))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !prefix.isEmpty {
                chapters.append(Chapter(title: "前言", start: 0, end: first.range.location))
            }
        }

        for (index, match) in matches.enumerated() {
            let start = match.range.location
            let end = index + 1 < matches.count ? matches[index + 1].range.location : nsText.length
            let rawTitle = nsText.substring(with: match.range).trimmingCharacters(in: .whitespacesAndNewlines)
            let title = rawTitle.isEmpty ? "第 \(index + 1) 章" : rawTitle
            chapters.append(Chapter(title: title, start: start, end: end))
        }

        return chapters
    }

    /// 找到包含指定 UTF-16 偏移的章节（找不到时返回最近的章节）。
    static func chapterIndex(for offset: Int, in chapters: [Chapter]) -> Int {
        guard !chapters.isEmpty else { return 0 }
        let target = max(0, offset)
        var low = 0
        var high = chapters.count - 1
        var answer = 0
        while low <= high {
            let mid = (low + high) / 2
            if chapters[mid].start <= target {
                answer = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return answer
    }

    // MARK: - 分句

    /// 把章节范围切成适合 TTS 的句子。返回的每个 NSRange 都已经去掉首尾空白。
    static func sentences(in text: NSString, range: NSRange) -> [NSRange] {
        let end = range.location + range.length
        guard range.length > 0, end <= text.length else { return [] }

        let maxSentenceLength = 300
        var result: [NSRange] = []
        var start = range.location
        var index = range.location
        var lastSoftBreak = -1

        func isWhitespace(_ c: unichar) -> Bool {
            c == 32 || c == 9 || c == 10 || c == 13 || c == 0x3000 || c == 0x00A0 || c == 0xFEFF
        }

        func isTerminator(_ c: unichar) -> Bool {
            // 。！？!?…
            c == 0x3002 || c == 0xFF01 || c == 0xFF1F || c == 0x21 || c == 0x3F || c == 0x2026
        }

        func isClosingMark(_ c: unichar) -> Bool {
            // ”’」』）】》〉〕］｝ "
            c == 0x201D || c == 0x2019 || c == 0x300D || c == 0x300F || c == 0xFF09
                || c == 0x3011 || c == 0x300B || c == 0x3009 || c == 0xFF3D || c == 0xFF5D
                || c == 0x22
        }

        func isSoftBreak(_ c: unichar) -> Bool {
            // ，,、：:；;
            c == 0xFF0C || c == 0x2C || c == 0x3001 || c == 0xFF1A || c == 0x3A || c == 0xFF1B || c == 0x3B
        }

        func appendTrimmed(_ r: NSRange) {
            guard r.length > 0 else { return }
            var location = r.location
            var length = r.length
            while length > 0, isWhitespace(text.character(at: location)) {
                location += 1
                length -= 1
            }
            while length > 0, isWhitespace(text.character(at: location + length - 1)) {
                length -= 1
            }
            if length > 0 {
                result.append(NSRange(location: location, length: length))
            }
        }

        while index < end {
            let c = text.character(at: index)

            if c == 10 || c == 13 {
                appendTrimmed(NSRange(location: start, length: index - start))
                index += 1
                start = index
                lastSoftBreak = -1
                continue
            }

            if isTerminator(c) {
                var next = index + 1
                while next < end {
                    let c2 = text.character(at: next)
                    if isTerminator(c2) || isClosingMark(c2) {
                        next += 1
                    } else {
                        break
                    }
                }
                appendTrimmed(NSRange(location: start, length: next - start))
                index = next
                start = next
                lastSoftBreak = -1
                continue
            }

            if isSoftBreak(c) {
                lastSoftBreak = index
            }

            if index - start + 1 >= maxSentenceLength {
                if lastSoftBreak >= start {
                    let cut = lastSoftBreak + 1
                    appendTrimmed(NSRange(location: start, length: cut - start))
                    index = cut
                    start = cut
                    lastSoftBreak = -1
                    continue
                } else {
                    var next = index + 1
                    // 不要把代理对从中间切开
                    if next - 1 < end {
                        let previous = text.character(at: next - 1)
                        if previous >= 0xD800, previous <= 0xDBFF, next < end {
                            next += 1
                        }
                    }
                    appendTrimmed(NSRange(location: start, length: next - start))
                    index = next
                    start = next
                    lastSoftBreak = -1
                    continue
                }
            }

            index += 1
        }

        if start < end {
            appendTrimmed(NSRange(location: start, length: end - start))
        }

        return result
    }

    /// 找到包含指定偏移的句子。偏移落在句间空白时取下一句；超过最后一句时取最后一句。
    static func sentenceIndex(for offset: Int, in sentences: [NSRange]) -> Int? {
        guard !sentences.isEmpty else { return nil }
        var low = 0
        var high = sentences.count - 1
        var answer = sentences.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let sentence = sentences[mid]
            if offset < sentence.location + sentence.length {
                answer = mid
                high = mid - 1
            } else {
                low = mid + 1
            }
        }
        return answer
    }

    // MARK: - 分页

    static func pages(for sentences: [NSRange], maxChars: Int = 280) -> [PageInfo] {
        guard !sentences.isEmpty else { return [] }
        var result: [PageInfo] = []
        var index = 0
        while index < sentences.count {
            let startIndex = index
            var charCount = 0
            var next = index
            while next < sentences.count {
                let length = sentences[next].length
                if next > startIndex, charCount + length > maxChars {
                    break
                }
                charCount += length
                next += 1
            }
            let first = sentences[startIndex]
            let last = sentences[next - 1]
            let endLocation = last.location + last.length
            result.append(PageInfo(
                sentenceRange: startIndex..<next,
                charRange: NSRange(location: first.location, length: endLocation - first.location)
            ))
            index = next
        }
        return result
    }

    static func pageIndex(forSentence sentenceIndex: Int, in pages: [PageInfo]) -> Int? {
        pages.firstIndex { $0.sentenceRange.contains(sentenceIndex) }
    }
}
