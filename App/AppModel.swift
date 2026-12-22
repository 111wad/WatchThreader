import AppKit
import Observation
import WatchThreaderCore

@MainActor @Observable
final class AppModel {
    enum Status: Equatable {
        case idle
        /// Recording, but the app is not open.
        case waiting
        case measuring
    }

    static let intervals = [0.5, 1, 2, 5]

    var target: Target? { didSet { updateTargetIsOpen() } }
    var interval = 1.0
    var errorMessage: String?

    private(set) var targetIsOpen = false
    private(set) var status = Status.idle
    private(set) var elapsed = 0.0
    private(set) var latest: Sample?
    private(set) var sessions: [Session] = []

    let settings = AppSettings()
    let updater = Updater()
    @ObservationIgnored let store = SessionStore()
    @ObservationIgnored private var recorder: Recorder?
    @ObservationIgnored private var activity: (any NSObjectProtocol)?

    var isRecording: Bool { status != .idle }

    init() {
        loadSessions()
        NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateTickReporting() }
        }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateTargetIsOpen() }
            }
        }
    }

    private func updateTargetIsOpen() {
        let path = target.map { URL(filePath: $0.path).resolvingSymlinksInPath().path }
        let isOpen = path != nil && NSWorkspace.shared.runningApplications.contains {
            !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().path == path
        }
        if isOpen != targetIsOpen { targetIsOpen = isOpen }
    }

    /// Starts recording, and then opens the app if needed so that its launch is measured too.
    func start() {
        guard let target, !isRecording else { return }
        do {
            recorder = try Recorder(
                target: target, interval: interval, modules: settings.modules, store: store,
                onTick: { [weak self] tick in
                    DispatchQueue.main.async { self?.show(tick) }
                },
                onError: { [weak self] error in
                    let message = error.localizedDescription
                    DispatchQueue.main.async { self?.errorMessage = "The recording could not be saved. \(message)" }
                })
        } catch {
            errorMessage = "The recording could not start. \(error.localizedDescription)"
            return
        }
        // Without this, App Nap would delay the timer while the window is hidden.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Recording \(target.name)")
        latest = nil
        elapsed = 0
        updateTargetIsOpen()
        status = targetIsOpen ? .measuring : .waiting
        updateTickReporting()
        if !targetIsOpen { open(target) }
    }

    @discardableResult
    func stop() -> Session? {
        guard let recorder else { return nil }
        let session = recorder.stop()
        self.recorder = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        status = .idle
        loadSessions()
        return session
    }

    func delete(_ session: Session) {
        do {
            try store.delete(session.id)
        } catch {
            errorMessage = "The recording could not be deleted. \(error.localizedDescription)"
        }
        loadSessions()
    }

    private func loadSessions() { sessions = store.sessions().filter { $0.endedAt != nil || recorder == nil } }

    private func open(_ target: Target) {
        NSWorkspace.shared.openApplication(
            at: URL(filePath: target.path), configuration: NSWorkspace.OpenConfiguration()
        ) { [weak self] _, error in
            guard let message = error?.localizedDescription else { return }
            DispatchQueue.main.async {
                self?.errorMessage = "\(target.name) could not be opened. \(message)"
            }
        }
    }

    private func show(_ tick: Recorder.Tick) {
        guard isRecording else { return }
        elapsed = tick.elapsed
        latest = tick.sample
        // The first reading is only a starting point, so it says nothing about whether the app is open.
        if tick.elapsed > 0 { status = tick.sample == nil ? .waiting : .measuring }
    }

    private func updateTickReporting() {
        // Not the app's own state, which the menu bar item keeps visible.
        let isVisible = NSApp.windows.contains {
            $0.identifier?.rawValue.hasPrefix(WindowID.recorder) == true && $0.occlusionState.contains(.visible)
        }
        recorder?.setReportsTicks(isVisible)
    }
}
