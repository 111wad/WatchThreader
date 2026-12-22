import AppKit
import Observation
import WatchThreaderCore

/// What the user chose in the settings window. Kept between launches.
@MainActor @Observable
final class AppSettings {
    /// Where WatchThreader stays while its windows are closed.
    enum Home: String, CaseIterable {
        case dock, menuBar
    }

    enum Appearance: String, CaseIterable {
        case dark, light, automatic
    }

    enum Icon: String, CaseIterable {
        case camo, digitalCamo, arctic, digitalArctic
    }

    private enum Key {
        static let home = "home"
        static let appearance = "appearance"
        static let icon = "icon"
        static let updates = "updates"
        /// The modules that are off are the ones stored, so that a module added in a later version starts on.
        static let modulesOff = "modulesOff"
    }

    var home: Home {
        didSet {
            guard home != oldValue else { return }
            Self.store(home.rawValue, Key.home)
            applyHome()
            // Leaving the Dock makes macOS hide the app's windows, and the user is still looking at one.
            DispatchQueue.main.async { NSApp.activate() }
        }
    }

    var appearance: Appearance {
        didSet {
            Self.store(appearance.rawValue, Key.appearance)
            applyAppearance()
        }
    }

    var icon: Icon {
        didSet {
            guard icon != oldValue else { return }
            Self.store(icon.rawValue, Key.icon)
            changeIconOfFile()
            NSApp.applicationIconImage = icon.image
        }
    }

    var updates: UpdateFrequency { didSet { Self.store(updates.rawValue, Key.updates) } }

    private(set) var modules: Set<Module> {
        didSet { Self.store(Set.all.subtracting(modules).map(\.rawValue).sorted(), Key.modulesOff) }
    }

    init() {
        home = Self.stored(Key.home) ?? .dock
        appearance = Self.stored(Key.appearance) ?? .dark
        icon = Self.stored(Key.icon) ?? .camo
        updates = Self.stored(Key.updates) ?? .everyLaunch
        let off = UserDefaults.standard.stringArray(forKey: Key.modulesOff) ?? []
        let on = Set.all.subtracting(off.compactMap(Module.init))
        modules = on.isEmpty ? .all : on
    }

    private static func store(_ value: Any, _ key: String) { UserDefaults.standard.set(value, forKey: key) }

    private static func stored<Value: RawRepresentable<String>>(_ key: String) -> Value? {
        UserDefaults.standard.string(forKey: key).flatMap { Value(rawValue: $0) }
    }

    /// A recording needs something to record, so the last module cannot be turned off.
    func canTurnOff(_ module: Module) -> Bool { modules != [module] }

    func set(_ module: Module, on: Bool) {
        if on { modules.insert(module) } else if canTurnOff(module) { modules.remove(module) }
    }

    func applyAtLaunch() {
        applyHome()
        applyAppearance()
        // The Dock already shows the icon of the file. An update brings back the original one.
        if icon != .camo, !hasChangedIconOfFile {
            changeIconOfFile()
            NSApp.applicationIconImage = icon.image
        }
    }

    private func applyHome() { NSApp.setActivationPolicy(home == .dock ? .regular : .accessory) }

    private func applyAppearance() {
        NSApp.appearance =
            switch appearance {
            case .dark: NSAppearance(named: .darkAqua)
            case .light: NSAppearance(named: .aqua)
            case .automatic: nil
            }
    }

    // MARK: Icon

    /// Finder keeps the icon it was given in this file.
    private var hasChangedIconOfFile: Bool {
        FileManager.default.fileExists(atPath: Bundle.main.bundleURL.appending(path: "Icon\r").path)
    }

    /// Makes the icon stay in the Dock and in Finder while the app is closed. If the app is in a folder
    /// it cannot write to, the icon only changes while it is open.
    private func changeIconOfFile() {
        NSWorkspace.shared.setIcon(icon == .camo ? nil : icon.image, forFile: Bundle.main.bundlePath)
    }
}

extension AppSettings.Icon {
    /// An icon file has an image for each size. The Dock reduces a single large one badly, with jagged lines.
    var image: NSImage? {
        switch self {
        case .camo: NSImage(named: "Camo")
        case .digitalCamo: NSImage(named: "DigitalCamo")
        case .arctic: NSImage(named: "Arctic")
        case .digitalArctic: NSImage(named: "DigitalArctic")
        }
    }
}
