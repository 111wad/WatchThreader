import SwiftUI

/// The menu of the menu bar item. It shows no live figures, because redrawing them would cost energy all the time.
struct MenuBarMenu: View {
    @Environment(\.openWindow) private var openWindow
    let model: AppModel

    var body: some View {
        if let target = model.target {
            if model.isRecording {
                Text(model.status == .measuring ? "Recording \(target.name)" : "Waiting for \(target.name)")
                Button("Stop Recording") {
                    model.stop()
                    show(WindowID.history)
                }
            } else {
                Button("Record \(target.name)") { model.start() }
            }
        } else {
            Button("Choose an App…") { show(WindowID.recorder) }
        }
        Divider()
        if let release = model.updater.release {
            Button("Update to \(release.version)…") { show(WindowID.recorder) }
        }
        Button("Show WatchThreader") { show(WindowID.recorder) }
        Button("History") { show(WindowID.history) }
        Button("Settings…") { show(WindowID.settings) }
        Divider()
        Button("Quit WatchThreader") { NSApp.terminate(nil) }
    }

    /// An app outside the Dock is not brought to the front by itself.
    private func show(_ id: String) {
        NSApp.activate()
        openWindow(id: id)
    }
}
