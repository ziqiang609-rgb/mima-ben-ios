import SwiftUI

@main
struct MimaBenApp: App {
    @StateObject private var store = VaultStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .onChange(of: scenePhase) { phase in
                    // 切到后台立即上锁，清除内存中的明文与密钥
                    if phase == .background {
                        store.lock()
                    }
                }
        }
    }
}
