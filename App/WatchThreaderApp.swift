import SwiftUI

@main
struct WatchThreaderApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("WatchThreader", id: WindowID.recorder) {
            RecorderView()
                .environment(delegate.model)
                .preferredColorScheme(.dark)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Window("History", id: WindowID.history) {
            HistoryView()
                .environment(delegate.model)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 900, height: 720)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .keyboardShortcut("y")
    }
}

enum WindowID {
    static let recorder = "recorder"
    static let history = "history"
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    /// Closing the window during a recording leaves it running. The Dock icon brings the window back.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !model.isRecording }

    func applicationWillTerminate(_ notification: Notification) { model.stop() }
}
