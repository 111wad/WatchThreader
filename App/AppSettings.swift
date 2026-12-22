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

    private enum Key {
        static let home = "home"
        /// The modules that are off are the ones stored, so that a module added in a later version starts on.
        static let modulesOff = "modulesOff"
    }

    var home: Home {
        didSet {
            guard home != oldValue else { return }
            UserDefaults.standard.set(home.rawValue, forKey: Key.home)
            applyHome()
            // Leaving the Dock makes macOS hide the app's windows, and the user is still looking at one.
            DispatchQueue.main.async { NSApp.activate() }
        }
    }

    private(set) var modules: Set<Module> {
        didSet {
            UserDefaults.standard.set(Set.all.subtracting(modules).map(\.rawValue).sorted(), forKey: Key.modulesOff)
        }
    }

    init() {
        home = UserDefaults.standard.string(forKey: Key.home).flatMap(Home.init) ?? .dock
        let off = UserDefaults.standard.stringArray(forKey: Key.modulesOff) ?? []
        let on = Set.all.subtracting(off.compactMap(Module.init))
        modules = on.isEmpty ? .all : on
    }

    /// A recording needs something to record, so the last module cannot be turned off.
    func canTurnOff(_ module: Module) -> Bool { modules != [module] }

    func set(_ module: Module, on: Bool) {
        if on { modules.insert(module) } else if canTurnOff(module) { modules.remove(module) }
    }

    func applyHome() { NSApp.setActivationPolicy(home == .dock ? .regular : .accessory) }
}
