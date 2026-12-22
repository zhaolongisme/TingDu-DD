import Foundation
import Network

/// 一个极小的局域网 HTTP 服务，只做两件事：
/// 1. `GET /` 返回上传页面；
/// 2. `PUT /upload?name=xxx.txt` 把请求体流式写入临时文件，然后回调给上层导入。
///
/// 监听 8080...8090，遇到占用自动尝试下一个端口。所有网络回调都在内部串行队列上执行，
/// 上层通过回调拿到结果后自行切回主线程。
final class LANHTTPServer {
    private let queue = DispatchQueue(label: "TingDu.LANHTTPServer", qos: .userInitiated)
    private let uploadDirectory: URL
    private let maxUploadSize = 100 * 1024 * 1024

    private let onReady: (UInt16) -> Void
    private let onUpload: (URL, String) -> Void
    private let onError: (String) -> Void

    private var listener: NWListener?
    private var pendingPorts: [UInt16] = []
    private var isStopped = true
    private var connections: [ObjectIdentifier: NWConnection] = [:]

    init(
        onReady: @escaping (UInt16) -> Void,
        onUpload: @escaping (URL, String) -> Void,
        onError: @escaping (String) -> Void
    ) {
        self.onReady = onReady
        self.onUpload = onUpload
        self.onError = onError
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("TingDuUploads", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.uploadDirectory = directory
    }

    func start() {
        queue.async { [weak self] in
            self?.startOnQueue()
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.stopOnQueue()
        }
    }

    // MARK: - 监听

    private func startOnQueue() {
        guard isStopped else { return }
        isStopped = false
        pendingPorts = Array(UInt16(8080)...UInt16(8090))
        tryStartNextPort()
    }

    private func stopOnQueue() {
        isStopped = true
        pendingPorts.removeAll()
        listener?.cancel()
        listener = nil
        for connection in connections.values {
            connection.cancel()
        }
        connections.removeAll()
    }

    private func tryStartNextPort() {
        guard !isStopped else { return }
        guard !pendingPorts.isEmpty else {
            onError("无法在 8080-8090 之间启动上传服务，请稍后重试。")
            return
        }
        let port = pendingPorts.removeFirst()
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else {
            tryStartNextPort()
            return
        }
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            let listener = try NWListener(using: parameters, on: endpointPort)
            self.listener = listener
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                guard let self = self, let listener = listener, self.listener === listener else { return }
                switch state {
                case .ready:
                    self.onReady(port)
                case .failed:
                    listener.cancel()
                    if self.listener === listener { self.listener = nil }
                    if !self.isStopped { self.tryStartNextPort() }
                case .cancelled:
                    if self.listener === listener { self.listener = nil }
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            listener.start(queue: queue)
        } catch {
            tryStartNextPort()
        }
    }

    // MARK: - 连接

    private func accept(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.removeConnection(id)
            default:
                break
            }
        }
        connection.start(queue: queue)
        receiveHeader(connection: connection, buffer: Data())
    }

    private func removeConnection(_ id: ObjectIdentifier) {
        connections.removeValue(forKey: id)
    }

    private func receiveHeader(connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            if error != nil {
                connection.cancel()
                self.removeConnection(ObjectIdentifier(connection))
                return
            }

            var buffer = buffer
            if let data = data { buffer.append(data) }
            let delimiter = Data("\r\n\r\n".utf8)
            if let range = buffer.range(of: delimiter) {
                let headerData = buffer.subdata(in: 0..<range.lowerBound)
                let initialBody = buffer.subdata(in: range.upperBound..<buffer.count)
                self.handleRequest(connection: connection, headerData: headerData, initialBody: initialBody)
            } else if buffer.count > 64 * 1024 {
                self.sendError(connection, status: "431 Request Header Fields Too Large", message: "请求头太大")
            } else if isComplete {
                connection.cancel()
                self.removeConnection(ObjectIdentifier(connection))
            } else {
                self.receiveHeader(connection: connection, buffer: buffer)
            }
        }
    }

    // MARK: - 请求处理

    private func handleRequest(connection: NWConnection, headerData: Data, initialBody: Data) {
        let headerString = String(decoding: headerData, as: UTF8.self)
        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendError(connection, status: "400 Bad Request", message: "请求格式不正确")
            return
        }
        let requestParts = requestLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard requestParts.count >= 2 else {
            sendError(connection, status: "400 Bad Request", message: "请求格式不正确")
            return
        }
        let method = String(requestParts[0]).uppercased()
        let target = String(requestParts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }

        switch method {
        case "GET":
            if target == "/" || target.hasPrefix("/?") {
                sendResponse(
                    connection,
                    status: "200 OK",
                    contentType: "text/html; charset=utf-8",
                    body: Data(Self.uploadPage.utf8)
                )
            } else {
                sendError(connection, status: "404 Not Found", message: "页面不存在")
            }
        case "PUT", "POST":
            handleUpload(connection: connection, target: target, headers: headers, initialBody: initialBody)
        default:
            sendError(connection, status: "405 Method Not Allowed", message: "不支持的请求方式")
        }
    }

    private func handleUpload(
        connection: NWConnection,
        target: String,
        headers: [String: String],
        initialBody: Data
    ) {
        guard let url = URL(string: "http://localhost" + target),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.path == "/upload" else {
            sendError(connection, status: "404 Not Found", message: "上传地址不正确")
            return
        }
        guard let originalName = components.queryItems?.first(where: { $0.name == "name" })?.value,
              !originalName.isEmpty else {
            sendError(connection, status: "400 Bad Request", message: "缺少文件名")
            return
        }
        guard (originalName as NSString).pathExtension.lowercased() == "txt" else {
            sendError(connection, status: "400 Bad Request", message: "只支持 .txt 文件")
            return
        }
        guard let contentLength = headers["content-length"], let expectedLength = Int(contentLength), expectedLength > 0 else {
            sendError(connection, status: "411 Length Required", message: "缺少文件长度")
            return
        }
        guard expectedLength <= maxUploadSize else {
            sendError(connection, status: "413 Payload Too Large", message: "文件超过 100MB 上限")
            return
        }

        if headers["expect"]?.lowercased().contains("100-continue") == true {
            connection.send(
                content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8),
                completion: .contentProcessed { _ in }
            )
        }

        let tempURL = uploadDirectory.appendingPathComponent(UUID().uuidString + ".upload")
        guard FileManager.default.createFile(atPath: tempURL.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: tempURL) else {
            sendError(connection, status: "500 Internal Server Error", message: "无法创建临时文件")
            return
        }

        var received = 0
        if !initialBody.isEmpty {
            let remaining = expectedLength - received
            let chunk = initialBody.count > remaining ? Data(initialBody.prefix(remaining)) : initialBody
            do {
                try handle.write(contentsOf: chunk)
            } catch {
                abortUpload(connection: connection, handle: handle, tempURL: tempURL, status: "500 Internal Server Error", message: "写入文件失败")
                return
            }
            received += chunk.count
        }

        if received >= expectedLength {
            finishUpload(connection: connection, handle: handle, tempURL: tempURL, originalName: originalName)
        } else {
            receiveBody(
                connection: connection,
                handle: handle,
                tempURL: tempURL,
                originalName: originalName,
                expectedLength: expectedLength,
                received: received
            )
        }
    }

    private func receiveBody(
        connection: NWConnection,
        handle: FileHandle,
        tempURL: URL,
        originalName: String,
        expectedLength: Int,
        received: Int
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            if error != nil {
                self.abortUpload(connection: connection, handle: handle, tempURL: tempURL, status: "500 Internal Server Error", message: "接收文件失败")
                return
            }
            if let data = data, !data.isEmpty {
                let remaining = expectedLength - received
                let chunk = data.count > remaining ? Data(data.prefix(remaining)) : data
                do {
                    try handle.write(contentsOf: chunk)
                } catch {
                    self.abortUpload(connection: connection, handle: handle, tempURL: tempURL, status: "500 Internal Server Error", message: "写入文件失败")
                    return
                }
                let updated = received + chunk.count
                if updated >= expectedLength {
                    self.finishUpload(connection: connection, handle: handle, tempURL: tempURL, originalName: originalName)
                } else {
                    self.receiveBody(
                        connection: connection,
                        handle: handle,
                        tempURL: tempURL,
                        originalName: originalName,
                        expectedLength: expectedLength,
                        received: updated
                    )
                }
            } else if isComplete {
                self.abortUpload(connection: connection, handle: handle, tempURL: tempURL, status: "400 Bad Request", message: "文件没有传输完整")
            } else {
                self.receiveBody(
                    connection: connection,
                    handle: handle,
                    tempURL: tempURL,
                    originalName: originalName,
                    expectedLength: expectedLength,
                    received: received
                )
            }
        }
    }

    private func abortUpload(
        connection: NWConnection,
        handle: FileHandle,
        tempURL: URL,
        status: String,
        message: String
    ) {
        try? handle.close()
        try? FileManager.default.removeItem(at: tempURL)
        sendError(connection, status: status, message: message)
    }

    private func finishUpload(
        connection: NWConnection,
        handle: FileHandle,
        tempURL: URL,
        originalName: String
    ) {
        do {
            try handle.close()
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            sendError(connection, status: "500 Internal Server Error", message: "保存文件失败")
            return
        }
        sendJSON(connection, status: "200 OK", object: ["ok": true])
        onUpload(tempURL, originalName)
    }

    // MARK: - HTTP 响应

    private func sendJSON(_ connection: NWConnection, status: String, object: [String: Any]) {
        let body = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        sendResponse(connection, status: status, contentType: "application/json; charset=utf-8", body: body)
    }

    private func sendError(_ connection: NWConnection, status: String, message: String) {
        sendJSON(connection, status: status, object: ["ok": false, "error": message])
    }

    private func sendResponse(_ connection: NWConnection, status: String, contentType: String, body: Data) {
        let header = "HTTP/1.1 \(status)\r\n"
            + "Content-Type: \(contentType)\r\n"
            + "Content-Length: \(body.count)\r\n"
            + "Connection: close\r\n"
            + "Cache-Control: no-store\r\n"
            + "\r\n"
        var payload = Data(header.utf8)
        payload.append(body)
        connection.send(content: payload, completion: .contentProcessed { [weak self] _ in
            connection.cancel()
            self?.removeConnection(ObjectIdentifier(connection))
        })
    }

    // MARK: - 上传页面

    private static let uploadPage = #"""
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>上传到听读</title>
<style>
  :root {
    color-scheme: light dark;
    --bg: #f5f2ec;
    --card: #ffffff;
    --text: #24211c;
    --muted: #756d62;
    --accent: #b46a3c;
    --line: #e6dfd4;
    --ok: #2f8f5b;
    --bad: #c0392b;
  }
  @media (prefers-color-scheme: dark) {
    :root {
      --bg: #1c1a17;
      --card: #272420;
      --text: #f1ece3;
      --muted: #b1a89b;
      --accent: #d88a55;
      --line: #3a352e;
      --ok: #65c28f;
      --bad: #ef7b6d;
    }
  }
  * { box-sizing: border-box; }
  body {
    margin: 0;
    padding: 28px 18px 48px;
    background: var(--bg);
    color: var(--text);
    font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Microsoft YaHei", sans-serif;
  }
  main { max-width: 680px; margin: 0 auto; }
  h1 { margin: 0 0 8px; font-size: 26px; }
  .lead { margin: 0 0 22px; color: var(--muted); line-height: 1.65; }
  .card {
    background: var(--card);
    border: 1px solid var(--line);
    border-radius: 16px;
    padding: 18px;
    margin-bottom: 18px;
  }
  .drop {
    border: 2px dashed var(--line);
    border-radius: 14px;
    padding: 30px 18px;
    text-align: center;
    transition: .15s ease;
  }
  .drop.over { border-color: var(--accent); background: rgba(180, 106, 60, .08); }
  .drop p { margin: 8px 0; color: var(--muted); }
  input[type=file] { margin-top: 12px; max-width: 100%; }
  #results { margin-top: 16px; }
  .row {
    border-top: 1px solid var(--line);
    padding: 12px 0;
  }
  .row:first-child { border-top: 0; }
  .name { font-weight: 600; margin-bottom: 7px; word-break: break-all; }
  .bar { height: 8px; background: var(--line); border-radius: 8px; overflow: hidden; }
  .fill { height: 100%; width: 0; background: var(--accent); transition: width .15s linear; }
  .fill.ok { background: var(--ok); }
  .fill.bad { background: var(--bad); }
  .status { margin-top: 6px; font-size: 13px; color: var(--muted); }
  ul { margin: 0; padding-left: 20px; color: var(--muted); line-height: 1.8; }
  .hint { color: var(--muted); font-size: 13px; line-height: 1.7; margin-top: 10px; }
</style>
</head>
<body>
<main>
  <h1>上传到听读</h1>
  <p class="lead">把 TXT 小说发送到旁边这台 iPhone。上传完成后，回到手机上的「电脑上传」页面就能看到导入结果。</p>

  <div class="card">
    <div class="drop" id="drop">
      <div style="font-size:38px">📖</div>
      <div><strong>把 TXT 文件拖到这里</strong></div>
      <p>或者点击下面的按钮选择文件，可以一次选择多个。</p>
      <input type="file" id="files" accept=".txt,text/plain" multiple>
    </div>
    <div id="results"></div>
  </div>

  <div class="card">
    <ul>
      <li>只支持 <strong>.txt</strong> 文件，单个文件不超过 100MB。</li>
      <li>手机请保持「电脑上传」页面在前台，不要锁屏。</li>
      <li>手机和电脑必须连接同一个 Wi-Fi；如果打不开，检查 iPhone 的「本地网络」权限。</li>
      <li>所有文件只在当前局域网里传输，不经过互联网。</li>
    </ul>
  </div>
  <p class="hint">听读 · 离线本地朗读</p>
</main>

<script>
  const drop = document.getElementById('drop');
  const input = document.getElementById('files');
  const results = document.getElementById('results');

  function uploadFile(file) {
    const row = document.createElement('div');
    row.className = 'row';

    const name = document.createElement('div');
    name.className = 'name';
    name.textContent = file.name;

    const bar = document.createElement('div');
    bar.className = 'bar';
    const fill = document.createElement('div');
    fill.className = 'fill';
    bar.appendChild(fill);

    const status = document.createElement('div');
    status.className = 'status';
    status.textContent = '准备上传…';

    row.appendChild(name);
    row.appendChild(bar);
    row.appendChild(status);
    results.prepend(row);

    if (!/\.txt$/i.test(file.name)) {
      fill.classList.add('bad');
      fill.style.width = '100%';
      status.textContent = '只支持 .txt 文件';
      return Promise.resolve();
    }

    return new Promise((resolve) => {
      const xhr = new XMLHttpRequest();
      xhr.open('PUT', '/upload?name=' + encodeURIComponent(file.name));
      xhr.setRequestHeader('Content-Type', 'application/octet-stream');

      xhr.upload.onprogress = (event) => {
        if (event.lengthComputable) {
          const percent = Math.round(event.loaded * 100 / event.total);
          fill.style.width = percent + '%';
          status.textContent = '上传中 ' + percent + '%';
        }
      };
      xhr.onload = () => {
        if (xhr.status === 200) {
          fill.style.width = '100%';
          fill.classList.add('ok');
          status.textContent = '上传完成，请在手机上查看导入结果';
        } else {
          fill.classList.add('bad');
          fill.style.width = '100%';
          let message = '上传失败（' + xhr.status + '）';
          try {
            const body = JSON.parse(xhr.responseText);
            if (body && body.error) message += '：' + body.error;
          } catch (e) {}
          status.textContent = message;
        }
        resolve();
      };
      xhr.onerror = () => {
        fill.classList.add('bad');
        fill.style.width = '100%';
        status.textContent = '网络错误。请确认手机仍在此页面，并且和电脑在同一个 Wi-Fi。';
        resolve();
      };
      xhr.send(file);
    });
  }

  async function uploadFiles(fileList) {
    for (const file of Array.from(fileList)) {
      await uploadFile(file);
    }
  }

  input.addEventListener('change', () => {
    uploadFiles(input.files);
    input.value = '';
  });

  ['dragenter', 'dragover'].forEach((eventName) => {
    drop.addEventListener(eventName, (event) => {
      event.preventDefault();
      drop.classList.add('over');
    });
  });
  ['dragleave', 'drop'].forEach((eventName) => {
    drop.addEventListener(eventName, (event) => {
      event.preventDefault();
      drop.classList.remove('over');
    });
  });
  drop.addEventListener('drop', (event) => {
    if (event.dataTransfer && event.dataTransfer.files) {
      uploadFiles(event.dataTransfer.files);
    }
  });
</script>
</body>
</html>
"""#
}
