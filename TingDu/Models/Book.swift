import Foundation

struct Chapter: Codable, Hashable, Identifiable, Sendable {
    var id: Int { start }
    var title: String
    /// 章节正文在全书中的起始位置（UTF-16 偏移，含章节标题行）
    var start: Int
    /// 章节正文在全书中的结束位置（UTF-16 偏移，不包含结束位置）
    var end: Int
}

struct Book: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var title: String
    var fileName: String
    var fileSize: Int
    var addedAt: Date
    var encodingName: String
    var charCount: Int
    var chapters: [Chapter]
    /// 上次朗读到的大致位置（UTF-16 偏移，允许落在句子中间）
    var lastOffset: Int
    var lastChapterIndex: Int
    var lastReadAt: Date
    var finished: Bool

    var progress: Double {
        if finished { return 1 }
        guard charCount > 0 else { return 0 }
        return min(1, max(0, Double(lastOffset) / Double(charCount)))
    }

    var statusText: String {
        if finished { return "已读完" }
        if lastOffset <= 0 { return "未开始 · 共 \(max(chapters.count, 1)) 章" }
        let chapter = min(max(lastChapterIndex + 1, 1), max(chapters.count, 1))
        return "第 \(chapter)/\(max(chapters.count, 1)) 章 · \(Int((progress * 100).rounded()))%"
    }
}
