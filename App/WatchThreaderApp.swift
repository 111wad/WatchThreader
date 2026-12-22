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
        .windowStyle(.hiddenTitleBar)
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

        Window("Settings", id: WindowID.settings) {
            SettingsView()
                .environment(delegate.model)
                .preferredColorScheme(.dark)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .commandsRemoved()
        .commands { SettingsCommand() }

        MenuBarExtra(isInserted: menuBarItemIsShown) {
            MenuBarMenu(model: delegate.model)
        } label: {
            Image(systemName: delegate.model.isRecording ? "record.circle.fill" : "scope")
                .accessibilityLabel(delegate.model.isRecording ? "WatchThreader, recording" : "WatchThreader")
        }
    }

    private var menuBarItemIsShown: Binding<Bool> {
        let settings = delegate.model.settings
        // macOS sets it to false when the user drags the item out of the menu bar. The app then needs another place.
        return Binding(get: { settings.home == .menuBar }, set: { settings.home = $0 ? .menuBar : .dock })
    }
}

/// An ordinary window instead of SwiftUI's `Settings` scene, because it also has to open from the menu bar item.
private struct SettingsCommand: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { openWindow(id: WindowID.settings) }.keyboardShortcut(",")
        }
    }
}

enum WindowID {
    static let recorder = "recorder"
    static let history = "history"
    static let settings = "settings"
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationWillFinishLaunching(_ notification: Notification) { model.settings.applyHome() }

    /// It waits in the Dock or in the menu bar, which bring the window back.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) { model.stop() }
}
