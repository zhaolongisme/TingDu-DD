import XCTest
import CoreFoundation
@testable import TingDu

final class TextCodecTests: XCTestCase {
    private func gb18030(_ text: String) -> Data {
        let cf = CFStringEncodings.GB_18030_2000
        let ns = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(cf.rawValue))
        return text.data(using: String.Encoding(rawValue: ns))!
    }

    func testUTF8WithBOMAndCRLFNormalization() throws {
        let source = "第一章 开始\r\n你好。\r\n"
        var data = Data([0xEF, 0xBB, 0xBF])
        data.append(source.data(using: .utf8)!)

        let decoded = try TextCodec.decode(data: data)

        XCTAssertEqual(decoded.text, "第一章 开始\n你好。\n")
        XCTAssertEqual(decoded.encodingName, "UTF-8 (BOM)")
    }

    func testUTF16LittleEndianWithBOM() throws {
        let source = "测试文本\n第二行。"
        var data = Data([0xFF, 0xFE])
        data.append(source.data(using: .utf16LittleEndian)!)

        let decoded = try TextCodec.decode(data: data)

        XCTAssertEqual(decoded.text, source)
        XCTAssertEqual(decoded.encodingName, "UTF-16 LE")
    }

    func testUTF16WithoutBOMDetectedByZeroBytes() throws {
        let source = "Hello TingDu 12345"
        let data = source.data(using: .utf16LittleEndian)!

        let decoded = try TextCodec.decode(data: data)

        XCTAssertEqual(decoded.text, source)
        XCTAssertEqual(decoded.encodingName, "UTF-16 LE")
    }

    func testGB18030Fallback() throws {
        let source = "中文编码测试。\n第二行。"
        let data = gb18030(source)

        let decoded = try TextCodec.decode(data: data)

        XCTAssertEqual(decoded.text, source)
        XCTAssertEqual(decoded.encodingName, "GB18030")
    }

    func testEmptyFileThrows() {
        XCTAssertThrowsError(try TextCodec.decode(data: Data())) { error in
            guard let codecError = error as? TextCodecError else {
                XCTFail("Unexpected error: \(error)")
                return
            }
            switch codecError {
            case .emptyFile:
                break
            case .unsupportedEncoding:
                XCTFail("Expected emptyFile, got unsupportedEncoding")
            }
        }
    }
}
