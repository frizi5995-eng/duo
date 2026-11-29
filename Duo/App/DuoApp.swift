import SwiftUI
import SwiftData
import UIKit

@main
struct DuoApp: App {
    @State private var model = AppModel.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        HangWatchdog.startIfRequested()
        #endif
        if AppModel.shared.flags.uiTest {
            // Deterministic UI tests: no animation timing to wait for.
            UIView.setAnimationsEnabled(false)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .modelContainer(model.container)
                .tint(DS.accent)
                .preferredColorScheme(model.flags.forcedScheme)
                .onOpenURL { model.handle(url: $0) }
                .onChange(of: scenePhase) { _, phase in
                    // Links saved without a connection get their preview as soon as the app is back.
                    if phase == .active { Task { await model.library.refreshPending() } }
                }
        }
    }
}
