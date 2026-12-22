import XCTest
import Foundation

/// 端到端冒烟测试：模拟同一网络下的浏览器，把一个 TXT 上传到 App 的本地 HTTP 服务，
/// 然后确认书架出现新书、阅读页能进入朗读/暂停状态。
final class ReadingFlowUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    func testUploadFromWebAndStartReading() throws {
        addUIInterruptionMonitor(withDescription: "Local Network Permission") { alert in
            for label in ["Allow", "允许", "OK", "好"] {
                let button = alert.buttons[label]
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }

        // 1. 打开局域网上传面板
        let uploadButton = button("电脑上传")
        XCTAssertTrue(uploadButton.waitForExistence(timeout: 10), "书架上没有“电脑上传”入口")
        uploadButton.tap()

        // 2. 等本地服务启动，读取它实际监听的端口
        let portLabel = app.staticTexts
            .matching(NSPredicate(format: "label BEGINSWITH %@", "端口 "))
            .firstMatch
        XCTAssertTrue(portLabel.waitForExistence(timeout: 15), "上传服务没有启动（未看到“端口 N”），请检查局域网服务和启动日志")

        // 如果系统弹出“本地网络”授权框，点允许。
        allowLocalNetworkIfNeeded()

        let portText = portLabel.label.replacingOccurrences(of: "端口 ", with: "")
        guard let port = Int(portText) else {
            XCTFail("无法解析上传端口：\(portLabel.label)")
            return
        }

        // 3. 模拟浏览器（同一台模拟器的 loopback 也等价于同一局域网内的 HTTP 请求）上传
        let suffix = String(UUID().uuidString.prefix(6))
        let stem = "ui-\(suffix)"
        let filename = "\(stem).txt"
        let successText = app.staticTexts
            .matching(NSPredicate(format: "label == %@", "已加入书架"))
        let successesBefore = successText.count

        let body = """
        第一章 测试章节

        这是一段由界面测试上传的中文小说。它的作用是验证局域网上传、导入书架和朗读按钮是否工作。

        第二段文字继续用来检查分页和朗读进度，内容本身没有特别含义。

        第二章 最后一段

        故事到这里结束。谢谢你的朗读。
        """
        let status = try upload(port: port, filename: filename, content: body)
        XCTAssertEqual(status, 200, "上传接口没有返回 200")

        // 4. 等待导入完成（接口返回 200 后，App 还会写文件、解析章节）
        let deadline = Date().addingTimeInterval(25)
        var imported = false
        while Date() < deadline {
            if successText.count > successesBefore {
                imported = true
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTAssertTrue(imported, "上传后没有出现“已加入书架”，导入可能失败")

        let doneButton = button("完成")
        XCTAssertTrue(doneButton.waitForExistence(timeout: 5), "上传面板缺少“完成”按钮")
        doneButton.tap()

        // 5. 书架出现新书，点进去
        let bookTitle = app.staticTexts
            .matching(NSPredicate(format: "label == %@", stem))
            .firstMatch
        if bookTitle.waitForExistence(timeout: 10) {
            bookTitle.tap()
        } else {
            // SwiftUI 的 List 行有时只把标题放进 Button 的可访问标签里
            let bookButton = app.buttons
                .matching(NSPredicate(format: "label CONTAINS %@", stem))
                .firstMatch
            XCTAssertTrue(bookButton.waitForExistence(timeout: 5), "书架没有出现刚上传的书：\(stem)")
            bookButton.tap()
        }

        // 6. 进入朗读页，确认可以开始/暂停朗读
        let playButton = button("开始朗读")
        XCTAssertTrue(playButton.waitForExistence(timeout: 15), "阅读页没有出现“开始朗读”")
        playButton.tap()

        let pauseButton = button("暂停朗读")
        XCTAssertTrue(pauseButton.waitForExistence(timeout: 10), "点击开始朗读后没有进入朗读状态")
        RunLoop.current.run(until: Date().addingTimeInterval(2))

        pauseButton.tap()
        XCTAssertTrue(playButton.waitForExistence(timeout: 10), "暂停后没有回到“开始朗读”状态")
    }

    func testResumeAfterRelaunch() throws {
        addUIInterruptionMonitor(withDescription: "Local Network Permission") { alert in
            for label in ["Allow", "允许", "OK", "好"] {
                let button = alert.buttons[label]
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }

        // 1. 打开上传面板并获取端口
        let uploadButton = button("电脑上传")
        XCTAssertTrue(uploadButton.waitForExistence(timeout: 10), "书架上没有“电脑上传”入口")
        uploadButton.tap()

        let portLabel = app.staticTexts
            .matching(NSPredicate(format: "label BEGINSWITH %@", "端口 "))
            .firstMatch
        XCTAssertTrue(portLabel.waitForExistence(timeout: 15), "上传服务没有启动（未看到“端口 N”）")
        allowLocalNetworkIfNeeded()

        let portText = portLabel.label.replacingOccurrences(of: "端口 ", with: "")
        guard let port = Int(portText) else {
            XCTFail("无法解析上传端口：\(portLabel.label)")
            return
        }

        // 2. 上传一本独一无二的小书
        let stem = "resume-\(UUID().uuidString.prefix(6))"
        let filename = "\(stem).txt"
        let successText = app.staticTexts
            .matching(NSPredicate(format: "label == %@", "已加入书架"))
        let successesBefore = successText.count
        let body = """
        第一章 开始

        你好。这是第二句话，用来让朗读进度继续向前。第三句话在这里收尾。

        第二章 继续

        故事还在继续。最后一句。
        """
        let status = try upload(port: port, filename: filename, content: body)
        XCTAssertEqual(status, 200, "上传接口没有返回 200")

        let deadline = Date().addingTimeInterval(25)
        var imported = false
        while Date() < deadline {
            if successText.count > successesBefore {
                imported = true
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTAssertTrue(imported, "上传后没有出现“已加入书架”")

        let doneButton = button("完成")
        XCTAssertTrue(doneButton.waitForExistence(timeout: 5), "上传面板缺少“完成”按钮")
        doneButton.tap()

        // 3. 进入阅读页并开始朗读，等进度真正向前走
        tapBook(stem)
        let playButton = button("开始朗读")
        XCTAssertTrue(playButton.waitForExistence(timeout: 15), "阅读页没有出现“开始朗读”")
        playButton.tap()
        let pauseButton = button("暂停朗读")
        XCTAssertTrue(pauseButton.waitForExistence(timeout: 10), "点击开始朗读后没有进入朗读状态")

        let percentLabel = app.staticTexts
            .matching(NSPredicate(format: "label MATCHES %@", "^[0-9]{1,3}%$"))
            .firstMatch
        XCTAssertTrue(percentLabel.waitForExistence(timeout: 10), "没有找到朗读进度百分比")

        let progressDeadline = Date().addingTimeInterval(20)
        while Date() < progressDeadline && percentLabel.label == "0%" {
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        let progressBefore = parsePercent(percentLabel.label)
        XCTAssertGreaterThan(progressBefore, 0, "朗读开始后进度没有前进")

        pauseButton.tap()
        XCTAssertTrue(playButton.waitForExistence(timeout: 10), "暂停后没有回到“开始朗读”状态")
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))

        // 4. 模拟中断：回桌面触发后台保存，结束进程后冷启动
        XCUIDevice.shared.press(.home)
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        app.terminate()
        app.launch()

        // 5. 再打开同一本书，进度应保留且能继续朗读
        tapBook(stem)
        let resumeButton = button("开始朗读")
        XCTAssertTrue(resumeButton.waitForExistence(timeout: 15), "重启后没有回到阅读页")

        let restoredPercentLabel = app.staticTexts
            .matching(NSPredicate(format: "label MATCHES %@", "^[0-9]{1,3}%$"))
            .firstMatch
        XCTAssertTrue(restoredPercentLabel.waitForExistence(timeout: 10), "重启后没有找到进度百分比")
        XCTAssertGreaterThanOrEqual(parsePercent(restoredPercentLabel.label), progressBefore, "重启后朗读进度丢失或回退")

        resumeButton.tap()
        XCTAssertTrue(button("暂停朗读").waitForExistence(timeout: 10), "重启后无法继续朗读")
        button("暂停朗读").tap()
    }

    func testPlaybackContinuesInBackground() throws {
        addUIInterruptionMonitor(withDescription: "Local Network Permission") { alert in
            for label in ["Allow", "允许", "OK", "好"] {
                let button = alert.buttons[label]
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }

        let stem = "background-\(UUID().uuidString.prefix(6))"
        let body = """
        第一章 后台播放

        这是第一句，用来确认朗读已经开始。第二句话让声音继续播放。第三句话检查后台状态。第四句话保持朗读不断。第五句话测试进入后台后的运行。第六句话在后台继续前进。第七句话还没有结束。第八句话仍然保持播放。第九句话继续读下去。第十句话测试长一点的朗读。第十一句话接近结尾。第十二句话本章结束。

        第二章 备用章节

        这是第二章的开头。第二句话。最后一句。
        """
        try uploadNewBook(stem: stem, content: body)
        tapBook(stem)

        let playButton = button("开始朗读")
        XCTAssertTrue(playButton.waitForExistence(timeout: 15), "阅读页没有出现“开始朗读”")
        playButton.tap()

        let pauseButton = button("暂停朗读")
        XCTAssertTrue(pauseButton.waitForExistence(timeout: 10), "点击开始朗读后没有进入朗读状态")

        let percentLabel = app.staticTexts
            .matching(NSPredicate(format: "label MATCHES %@", "^[0-9]{1,3}%$"))
            .firstMatch
        XCTAssertTrue(percentLabel.waitForExistence(timeout: 10), "没有找到朗读进度百分比")

        let progressDeadline = Date().addingTimeInterval(20)
        while Date() < progressDeadline && percentLabel.label == "0%" {
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        let progressBeforeBackground = parsePercent(percentLabel.label)
        XCTAssertGreaterThan(progressBeforeBackground, 0, "朗读开始后进度没有前进")

        // 回桌面：如果后台音频模式生效，进程应保持运行，朗读进度继续前进。
        XCUIDevice.shared.press(.home)
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        XCTAssertEqual(app.state, .runningBackground, "App 进入后台后被挂起（后台音频模式可能没有生效）")

        app.activate()
        XCTAssertTrue(button("暂停朗读").waitForExistence(timeout: 10), "从后台回来时朗读已停止")

        let progressAfterBackground = parsePercent(
            app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "^[0-9]{1,3}%$")).firstMatch.label
        )
        XCTAssertGreaterThan(progressAfterBackground, progressBeforeBackground, "后台期间朗读进度没有前进")
        button("暂停朗读").tap()
    }

    /// 性能采样用：持续朗读一段时间，期间外部用 xctrace 采样 CPU/热状态。
    func testSustainedPlayback() throws {
        addUIInterruptionMonitor(withDescription: "Local Network Permission") { alert in
            for label in ["Allow", "允许", "OK", "好"] {
                let button = alert.buttons[label]
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }

        let stem = "profile-\(UUID().uuidString.prefix(6))"
        let lines = (1...80).map { index in
            "第\(index)句，这是一段用于持续朗读性能观察的中文测试文本，请不要中断。"
        }.joined(separator: "\n\n")
        let body = "第一章 持续朗读\n\n\(lines)\n\n第二章 备用章节\n\n最后一句。"
        try uploadNewBook(stem: stem, content: body)
        tapBook(stem)

        let playButton = button("开始朗读")
        XCTAssertTrue(playButton.waitForExistence(timeout: 15), "阅读页没有出现“开始朗读”")
        playButton.tap()
        let pauseButton = button("暂停朗读")
        XCTAssertTrue(pauseButton.waitForExistence(timeout: 10), "点击开始朗读后没有进入朗读状态")

        RunLoop.current.run(until: Date().addingTimeInterval(75))
        XCTAssertTrue(pauseButton.exists, "持续朗读期间 App 退出了朗读状态")
        pauseButton.tap()
    }

    func testVoiceSettingsChangeWhilePlaying() throws {
        let stem = "settings-\(UUID().uuidString.prefix(6))"
        let body = """
        第一章 设置测试

        这是测试语音设置界面的正文。朗读开始后打开设置，切换音色，再回到阅读页确认朗读仍在继续。

        这一段文字用来延长朗读时间，确保在设置页操作期间朗读不会提前结束。它没有特别含义。

        第二章 结束

        谢谢你的朗读，测试到这里结束。
        """
        try uploadNewBook(stem: stem, content: body)
        tapBook(stem)

        let playButton = button("开始朗读")
        XCTAssertTrue(playButton.waitForExistence(timeout: 15), "阅读页没有出现“开始朗读”")
        playButton.tap()
        let pauseButton = button("暂停朗读")
        XCTAssertTrue(pauseButton.waitForExistence(timeout: 10), "点击开始朗读后没有进入朗读状态")

        let settingsButton = button("朗读设置")
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "阅读页没有出现“朗读设置”")
        settingsButton.tap()
        XCTAssertTrue(app.navigationBars["朗读设置"].waitForExistence(timeout: 10), "朗读设置页没有打开")

        let beibei = app.buttons
            .matching(NSPredicate(format: "label CONTAINS %@", "小北"))
            .firstMatch
        XCTAssertTrue(beibei.waitForExistence(timeout: 10), "设置页没有列出 Kokoro 音色")
        beibei.tap()

        let xiaoxiao = app.buttons
            .matching(NSPredicate(format: "label CONTAINS %@", "晓晓"))
            .firstMatch
        XCTAssertTrue(xiaoxiao.waitForExistence(timeout: 10), "设置页没有“晓晓”音色")
        xiaoxiao.tap()

        app.swipeUp()
        app.swipeDown()
        button("完成").tap()

        XCTAssertTrue(pauseButton.waitForExistence(timeout: 10), "切换语音后朗读没有继续")
        pauseButton.tap()
        XCTAssertTrue(playButton.waitForExistence(timeout: 10), "暂停后没有回到“开始朗读”")
    }

    /// 回归：朗读过程中长按正文区域 30 秒，松手后进度必须继续前进（原问题会卡在 2~6%）。
    func testLongPressDoesNotStallPlayback() throws {
        addUIInterruptionMonitor(withDescription: "Local Network Permission") { alert in
            for label in ["Allow", "允许", "OK", "好"] {
                let button = alert.buttons[label]
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }

        let stem = "longpress-\(UUID().uuidString.prefix(6))"
        let lines = (1...100).map { index in
            "第\(index)句，这是用于验证长按朗读稳定性的中文测试文本。"
        }.joined(separator: "\n\n")
        let body = "第一章 长按稳定性\n\n\(lines)\n\n第二章 备用章节\n\n最后一句。"
        try uploadNewBook(stem: stem, content: body)
        tapBook(stem)

        let playButton = button("开始朗读")
        XCTAssertTrue(playButton.waitForExistence(timeout: 15), "阅读页没有出现“开始朗读”")
        playButton.tap()
        let pauseButton = button("暂停朗读")
        XCTAssertTrue(pauseButton.waitForExistence(timeout: 10), "点击开始朗读后没有进入朗读状态")

        let percentLabel = app.staticTexts
            .matching(NSPredicate(format: "label MATCHES %@", "^[0-9]{1,3}%$"))
            .firstMatch
        XCTAssertTrue(percentLabel.waitForExistence(timeout: 10), "没有找到朗读进度百分比")
        let startDeadline = Date().addingTimeInterval(25)
        while Date() < startDeadline && parsePercent(percentLabel.label) == 0 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        let beforePress = parsePercent(percentLabel.label)
        XCTAssertGreaterThan(beforePress, 0, "朗读开始后进度没有前进")

        let textArea = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.38))
        textArea.press(forDuration: 30)

        XCTAssertTrue(pauseButton.exists, "长按松开后朗读状态已停止")
        let afterRelease = parsePercent(percentLabel.label)
        RunLoop.current.run(until: Date().addingTimeInterval(8))
        let afterWait = parsePercent(percentLabel.label)
        XCTAssertGreaterThan(
            afterWait,
            afterRelease,
            "长按松开后进度停在 \(afterRelease)%（原文 \(beforePress)%），朗读未继续"
        )
        XCTAssertLessThan(afterWait, 100, "测试章节在长按前就快读完了，需要加长样本")
        pauseButton.tap()
    }

    // MARK: - Helpers

    private func uploadNewBook(stem: String, content: String) throws {
        let uploadButton = button("电脑上传")
        XCTAssertTrue(uploadButton.waitForExistence(timeout: 10), "书架上没有“电脑上传”入口")
        uploadButton.tap()

        let portLabel = app.staticTexts
            .matching(NSPredicate(format: "label BEGINSWITH %@", "端口 "))
            .firstMatch
        XCTAssertTrue(portLabel.waitForExistence(timeout: 15), "上传服务没有启动（未看到“端口 N”）")
        allowLocalNetworkIfNeeded()

        let portText = portLabel.label.replacingOccurrences(of: "端口 ", with: "")
        guard let port = Int(portText) else {
            XCTFail("无法解析上传端口：\(portLabel.label)")
            return
        }

        let successText = app.staticTexts
            .matching(NSPredicate(format: "label == %@", "已加入书架"))
        let successesBefore = successText.count
        let status = try upload(port: port, filename: "\(stem).txt", content: content)
        XCTAssertEqual(status, 200, "上传接口没有返回 200")

        let deadline = Date().addingTimeInterval(25)
        var imported = false
        while Date() < deadline {
            if successText.count > successesBefore {
                imported = true
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTAssertTrue(imported, "上传后没有出现“已加入书架”")

        let doneButton = button("完成")
        XCTAssertTrue(doneButton.waitForExistence(timeout: 5), "上传面板缺少“完成”按钮")
        doneButton.tap()
    }

    private func button(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// 从书架点开指定书名的书。SwiftUI 的 List 行有时只把标题放进 Button 的可访问标签里。
    private func tapBook(_ stem: String) {
        let bookTitle = app.staticTexts
            .matching(NSPredicate(format: "label == %@", stem))
            .firstMatch
        if bookTitle.waitForExistence(timeout: 10) {
            bookTitle.tap()
            return
        }
        let bookButton = app.buttons
            .matching(NSPredicate(format: "label CONTAINS %@", stem))
            .firstMatch
        XCTAssertTrue(bookButton.waitForExistence(timeout: 5), "书架没有出现书：\(stem)")
        bookButton.tap()
    }

    private func parsePercent(_ text: String) -> Int {
        Int(text.replacingOccurrences(of: "%", with: "")) ?? 0
    }

    /// 本地 HTTP 上传。模拟器里的 loopback 请求可以直接到达 App 的 NWListener。
    private func upload(port: Int, filename: String, content: String) throws -> Int {
        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = port
        components.path = "/upload"
        components.queryItems = [URLQueryItem(name: "name", value: filename)]
        guard let url = components.url else {
            throw NSError(domain: "ReadingFlowUITests", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法构造上传 URL"])
        }

        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.httpBody = content.data(using: .utf8)
        request.timeoutInterval = 15

        let finished = expectation(description: "HTTP upload \(filename)")
        var status = -1
        var failure: Error?

        URLSession.shared.dataTask(with: request) { _, response, error in
            if let error {
                failure = error
            } else if let http = response as? HTTPURLResponse {
                status = http.statusCode
            }
            finished.fulfill()
        }.resume()

        wait(for: [finished], timeout: 20)
        if let failure {
            throw failure
        }
        return status
    }

    /// 处理“本地网络”系统弹窗。模拟器上有时不弹，所以最多等 1.5 秒。
    private func allowLocalNetworkIfNeeded() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let candidates: [XCUIApplication] = [app!, springboard]
        for candidate in candidates {
            let alert = candidate.alerts.firstMatch
            if alert.waitForExistence(timeout: 1.5) {
                for label in ["Allow", "允许", "OK", "好"] {
                    let button = alert.buttons[label]
                    if button.exists {
                        button.tap()
                        return
                    }
                }
            }
        }
    }
}
