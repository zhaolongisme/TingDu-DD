import Foundation
import CoreFoundation

enum TextCodecError: LocalizedError {
    case emptyFile
    case unsupportedEncoding

    var errorDescription: String? {
        switch self {
        case .emptyFile:
            return "文件是空的，没有可朗读的内容。"
        case .unsupportedEncoding:
            return "无法识别文件编码。请把 TXT 另存为 UTF-8 或 GB18030 后再试。"
        }
    }
}

struct DecodedText: Sendable {
    let text: String
    let encodingName: String
}

enum TextCodec {
    private static let gb18030Encoding: String.Encoding = {
        let cf = CFStringEncodings.GB_18030_2000
        let ns = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(cf.rawValue))
        return String.Encoding(rawValue: ns)
    }()

    static func decode(data: Data) throws -> DecodedText {
        guard !data.isEmpty else { throw TextCodecError.emptyFile }

        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            let body = data.dropFirst(3)
            if let text = String(data: body, encoding: .utf8) {
                return DecodedText(text: normalize(text), encodingName: "UTF-8 (BOM)")
            }
        }
        if data.starts(with: [0xFF, 0xFE]) {
            let body = data.dropFirst(2)
            if let text = String(data: body, encoding: .utf16LittleEndian) {
                return DecodedText(text: normalize(text), encodingName: "UTF-16 LE")
            }
        }
        if data.starts(with: [0xFE, 0xFF]) {
            let body = data.dropFirst(2)
            if let text = String(data: body, encoding: .utf16BigEndian) {
                return DecodedText(text: normalize(text), encodingName: "UTF-16 BE")
            }
        }

        if let text = decodeLikelyUTF16(data) {
            return text
        }

        if let text = String(data: data, encoding: .utf8) {
            return DecodedText(text: normalize(text), encodingName: "UTF-8")
        }

        if let text = String(data: data, encoding: gb18030Encoding) {
            return DecodedText(text: normalize(text), encodingName: "GB18030")
        }

        throw TextCodecError.unsupportedEncoding
    }

    /// 没有 BOM 的 UTF-16 文件：英文/数字多时会出现规律性的 0 字节，用这个特征识别。
    private static func decodeLikelyUTF16(_ data: Data) -> DecodedText? {
        guard data.count >= 4, data.count % 2 == 0 else { return nil }
        let sampleLength = min(data.count, 1024)
        let start = data.startIndex
        var evenZeros = 0
        var oddZeros = 0
        for i in 0..<sampleLength {
            if data[start + i] == 0 {
                if i % 2 == 0 { evenZeros += 1 } else { oddZeros += 1 }
            }
        }
        let half = sampleLength / 2
        let threshold = max(half / 4, 2)

        // 小端：ASCII 的 0 出现在奇数下标
        if oddZeros >= threshold, oddZeros > evenZeros * 2 {
            if let text = String(data: data, encoding: .utf16LittleEndian), !text.contains("\u{FFFD}") {
                return DecodedText(text: normalize(text), encodingName: "UTF-16 LE")
            }
        }
        // 大端：ASCII 的 0 出现在偶数下标
        if evenZeros >= threshold, evenZeros > oddZeros * 2 {
            if let text = String(data: data, encoding: .utf16BigEndian), !text.contains("\u{FFFD}") {
                return DecodedText(text: normalize(text), encodingName: "UTF-16 BE")
            }
        }
        return nil
    }

    private static func normalize(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }
}
