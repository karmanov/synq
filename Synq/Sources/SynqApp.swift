import SwiftUI

@main
struct SynqApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = DownloadStore()

    var body: some Scene {
        WindowGroup {
            RootView(store: store)
                .onChange(of: scenePhase) { _, newPhase in
                    switch newPhase {
                    case .active:
                        store.startPolling()
                    case .background, .inactive:
                        store.stopPolling()
                    @unknown default:
                        break
                    }
                }
        }
    }
}
