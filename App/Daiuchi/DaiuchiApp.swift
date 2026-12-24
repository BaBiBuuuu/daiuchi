import SwiftUI
import UIKit

@main
struct DaiuchiApp: App {
    @StateObject private var app = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView(announcer: app.announcer)
                .environmentObject(app)
                .preferredColorScheme(.dark)
                .task {
                    // 対局中に自動でロックされないようにする（UR-753）
                    UIApplication.shared.isIdleTimerDisabled = true
                    await app.startCamera()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        UIApplication.shared.isIdleTimerDisabled = true
                        app.capture.start()
                    }
                }
        }
    }
}
