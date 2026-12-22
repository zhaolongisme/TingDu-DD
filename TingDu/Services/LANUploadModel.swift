import Foundation
import Combine

@MainActor
final class LANUploadModel: ObservableObject {
    struct UploadItem: Identifiable {
        enum Status {
            case importing
            case success
            case failure(String)
        }

        let id: UUID
        let name: String
        var status: Status

        init(name: String, status: Status) {
            self.id = UUID()
            self.name = name
            self.status = status
        }
    }

    @Published private(set) var isRunning = false
    @Published private(set) var addresses: [String] = []
    @Published private(set) var port: UInt16 = 0
    @Published private(set) var errorMessage: String?
    @Published private(set) var uploads: [UploadItem] = []

    private let importFile: (URL, String) async throws -> Void
    private var server: LANHTTPServer?
    private var isStarting = false
    /// 每次启动/停止都递增；晚到的旧服务回调会因代数不匹配被忽略。
    private var startGeneration = 0

    init(importFile: @escaping (URL, String) async throws -> Void) {
        self.importFile = importFile
    }

    func start() {
        guard !isRunning, !isStarting else { return }
        isStarting = true
        errorMessage = nil
        startGeneration &+= 1
        let generation = startGeneration

        let server = LANHTTPServer(
            onReady: { [weak self] port in
                Task { @MainActor [weak self] in
                    self?.handleReady(port: port, generation: generation)
                }
            },
            onUpload: { [weak self] url, name in
                Task { @MainActor [weak self] in
                    self?.handleUploaded(url: url, name: name)
                }
            },
            onError: { [weak self] message in
                Task { @MainActor [weak self] in
                    self?.handleFailure(message, generation: generation)
                }
            }
        )
        self.server = server
        server.start()
    }

    func stop() {
        startGeneration &+= 1
        isStarting = false
        isRunning = false
        port = 0
        addresses = []
        server?.stop()
        server = nil
    }

    func refreshAddresses() {
        addresses = LANAddress.currentIPv4Addresses()
    }

    var primaryURL: String? {
        guard let ip = addresses.first, port != 0 else { return nil }
        return "http://\(ip):\(port)"
    }

    var extraURLs: [String] {
        guard port != 0 else { return [] }
        return addresses.dropFirst().map { "http://\($0):\(port)" }
    }

    private func handleReady(port: UInt16, generation: Int) {
        guard generation == startGeneration, isStarting else { return }
        isStarting = false
        isRunning = true
        self.port = port
        refreshAddresses()
    }

    private func handleFailure(_ message: String, generation: Int) {
        guard generation == startGeneration else { return }
        isStarting = false
        isRunning = false
        port = 0
        addresses = []
        errorMessage = message
        server = nil
    }

    private func handleUploaded(url: URL, name: String) {
        let item = UploadItem(name: name, status: .importing)
        uploads.insert(item, at: 0)
        if uploads.count > 20 {
            uploads.removeLast(uploads.count - 20)
        }

        let itemID = item.id
        Task { [importFile] in
            defer { try? FileManager.default.removeItem(at: url) }
            do {
                try await importFile(url, name)
                if let index = uploads.firstIndex(where: { $0.id == itemID }) {
                    uploads[index].status = .success
                }
            } catch {
                if let index = uploads.firstIndex(where: { $0.id == itemID }) {
                    uploads[index].status = .failure(error.localizedDescription)
                }
            }
        }
    }
}
