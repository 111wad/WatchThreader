import AppKit
import Observation
import WatchThreaderCore

/// Looks for new versions on GitHub and installs them when the user asks for it.
@MainActor @Observable
final class Updater {
    enum State: Equatable {
        case idle, checking, upToDate
        case available(Release)
        case installing(Release)
        /// The release is nil if the check is what failed.
        case failed(String, Release?)
    }

    static let installedVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    private static let lastCheckKey = "lastUpdateCheck"

    private(set) var state = State.idle
    /// When GitHub last answered.
    private(set) var lastCheck = UserDefaults.standard.object(forKey: lastCheckKey) as? Date

    var isBusy: Bool {
        switch state {
        case .checking, .installing: true
        default: false
        }
    }

    /// The version waiting to be installed, if there is one.
    var release: Release? {
        switch state {
        case .available(let release), .installing(let release), .failed(_, let release?): release
        default: nil
        }
    }

    /// Does nothing if it is not time yet. An error is not shown, because nobody asked for the check.
    func checkIfDue(_ frequency: UpdateFrequency, isLaunch: Bool) {
        guard release == nil, frequency.isDue(last: lastCheck, isLaunch: isLaunch) else { return }
        Task { await check(showsErrors: false) }
    }

    func check(showsErrors: Bool = true) async {
        guard !isBusy else { return }
        state = .checking
        do {
            let release = try await Release.latest()
            let now = Date.now
            lastCheck = now
            UserDefaults.standard.set(now, forKey: Self.lastCheckKey)
            state = release.isNewer(than: Self.installedVersion) ? .available(release) : .upToDate
        } catch {
            state = showsErrors ? .failed(error.localizedDescription, nil) : .idle
        }
    }

    /// Replaces the app and opens the new version.
    func install() async {
        guard let release, !isBusy else { return }
        state = .installing(release)
        let app = Bundle.main.bundleURL
        do {
            try await UpdateInstaller.install(release, over: app)
            try openAgainAfterQuitting(app)
            NSApp.terminate(nil)
        } catch {
            state = .failed(error.localizedDescription, release)
        }
    }

    private func openAgainAfterQuitting(_ app: URL) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = [
            "-c", #"while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open "$2""#, "sh",
            String(ProcessInfo.processInfo.processIdentifier), app.path,
        ]
        try process.run()
    }
}
