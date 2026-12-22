import SwiftUI

@main
struct TingDuApp: App {
    @StateObject private var store = BookStore()

    var body: some Scene {
        WindowGroup {
            BookshelfView()
                .environmentObject(store)
                .task {
                    // 提前加载并预热 Kokoro，避免用户第一次点“朗读”时等待模型初始化。
                    await KokoroSpeechEngine.shared.preload()
                }
        }
    }
}
