import AppKit
import WatchThreaderCore

/// Finds the apps the user can choose from.
enum AppCatalog {
    private static let folders = [
        "/Applications", "/System/Applications", NSHomeDirectory() + "/Applications",
    ]

    /// Apps with a Dock icon, plus menu bar apps the user installed.
    @MainActor static func running() -> [Target] {
        let apps = NSWorkspace.shared.runningApplications.filter { app in
            // An app inside another app is a helper, and is measured together with its owner.
            guard let path = app.bundleURL?.path, path.hasSuffix(".app"), !path.contains(".app/") else { return false }
            return app.activationPolicy == .regular
                || app.activationPolicy == .accessory && folders.contains { path.hasPrefix($0 + "/") }
        }
        return sortedWithoutRepeats(apps.compactMap { $0.bundleURL.flatMap(target) })
    }

    /// Apps in the usual folders and one level of subfolders, such as Utilities.
    static func installed() -> [Target] {
        let found = folders.flatMap { folder in
            contents(of: URL(filePath: folder)).flatMap { item in
                item.pathExtension == "app" ? [item] : item.hasDirectoryPath ? contents(of: item) : []
            }
        }
        return sortedWithoutRepeats(found.filter { $0.pathExtension == "app" }.compactMap(target))
    }

    static func target(at url: URL) -> Target? {
        guard let bundle = Bundle(url: url), bundle.executableURL != nil else { return nil }
        let info = bundle.infoDictionary
        return Target(
            name: FileManager.default.displayName(atPath: url.path).replacing(/\.app$/, with: ""),
            bundleID: bundle.bundleIdentifier,
            version: info?["CFBundleShortVersionString"] as? String ?? info?["CFBundleVersion"] as? String,
            path: url.path)
    }

    private static func contents(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
    }

    private static func sortedWithoutRepeats(_ targets: [Target]) -> [Target] {
        Set(targets).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
