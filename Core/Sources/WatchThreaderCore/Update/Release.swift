import Foundation

/// A version of WatchThreader published on GitHub.
public struct Release: Sendable, Equatable {
    public struct Archive: Sendable, Equatable {
        var url: URL
        /// Calculated by GitHub when the file was uploaded, in lowercase hexadecimal.
        var sha256: String
    }

    /// Without the "v" of the tag, such as "1.0.0".
    public var version: String
    /// The page with the release notes.
    public var page: URL
    /// Nil if the release has nothing that can be installed.
    public var archive: Archive?

    public func isNewer(than installed: String) -> Bool {
        version.compare(installed, options: .numeric) == .orderedDescending
    }
}

extension Release {
    /// Drafts and pre-releases are never the latest release.
    private static let latestURL = URL(string: "https://api.github.com/repos/111wad/WatchThreader/releases/latest")!

    public static func latest() async throws -> Release {
        var request = URLRequest(url: latestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        // Without it, macOS would send its version and that of the system.
        request.setValue("WatchThreader", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.noAnswer }
        return try Release(gitHubAnswer: data)
    }

    init(gitHubAnswer: Data) throws {
        struct Answer: Decodable {
            struct Asset: Decodable {
                let name: String
                let digest: String?
                let browser_download_url: URL
            }
            let tag_name: String
            let html_url: URL
            let assets: [Asset]
        }
        let answer = try JSONDecoder().decode(Answer.self, from: gitHubAnswer)
        version = String(answer.tag_name.drop { $0 == "v" })
        page = answer.html_url

        let prefix = "sha256:"
        let file = answer.assets.first { $0.name.hasSuffix(".zip") }
        if let file, let digest = file.digest, digest.hasPrefix(prefix), file.browser_download_url.scheme == "https" {
            archive = Archive(url: file.browser_download_url, sha256: digest.dropFirst(prefix.count).lowercased())
        }
    }
}

public enum UpdateFrequency: String, CaseIterable, Sendable {
    case everyLaunch, weekly, monthly, never

    /// - Parameter last: When GitHub last answered. Nil if it never has.
    public func isDue(last: Date?, now: Date = .now, isLaunch: Bool) -> Bool {
        let day = 86400.0
        let wait: Double
        switch self {
        case .everyLaunch: return isLaunch
        case .weekly: wait = 7 * day
        case .monthly: wait = 30 * day
        case .never: return false
        }
        // A date in the future means that the clock was changed.
        guard let last, last <= now else { return true }
        return now.timeIntervalSince(last) >= wait
    }
}

public enum UpdateError: LocalizedError, Equatable {
    case noAnswer, nothingToInstall, damagedDownload, wrongApp, needsNewerSystem(String), cannotWrite

    public var errorDescription: String? {
        switch self {
        case .noAnswer: "GitHub did not answer. Try again later."
        case .nothingToInstall: "This release has to be downloaded by hand."
        case .damagedDownload: "The download is damaged. Try again."
        case .wrongApp: "The download is not the expected version of WatchThreader."
        case .needsNewerSystem(let version): "This release needs macOS \(version)."
        case .cannotWrite: "WatchThreader cannot replace itself in this folder. Download the release by hand."
        }
    }
}
