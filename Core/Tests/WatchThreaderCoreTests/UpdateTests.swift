import CryptoKit
import Foundation
import Testing
@testable import WatchThreaderCore

@Suite struct UpdateTests {
    @Test(arguments: [
        ("1.0.1", "1.0.0", true), ("1.10.0", "1.9.0", true), ("1.0.0", "1.0.0", false), ("0.3.0", "1.0.0", false),
    ])
    func comparesVersions(release: String, installed: String, isNewer: Bool) {
        let release = Release(version: release, page: URL(filePath: "/"), archive: nil)
        #expect(release.isNewer(than: installed) == isNewer)
    }

    @Test func readsTheAnswerOfGitHub() throws {
        func answer(_ asset: String) -> Data {
            Data(#"{"tag_name": "v1.2.3", "html_url": "https://github.com/a/b", "draft": false, "assets": [\#(asset)]}"#.utf8)
        }
        let release = try Release(gitHubAnswer: answer(
            #"{"name": "App.zip", "digest": "sha256:AB12", "browser_download_url": "https://github.com/App.zip"}"#))
        #expect(release.version == "1.2.3")
        #expect(release.archive == .init(url: URL(string: "https://github.com/App.zip")!, sha256: "ab12"))

        // Without a checksum, or without encryption, there is nothing it can install safely.
        for asset in [
            #"{"name": "App.zip", "browser_download_url": "https://github.com/App.zip"}"#,
            #"{"name": "App.zip", "digest": "sha256:ab", "browser_download_url": "http://github.com/App.zip"}"#, "",
        ] {
            #expect(try Release(gitHubAnswer: answer(asset)).archive == nil)
        }
    }

    @Test func checksWhenItIsDue() {
        let now = Date(timeIntervalSince1970: 1_000_000_000)
        func isDue(_ frequency: UpdateFrequency, daysAgo: Double?, isLaunch: Bool = true) -> Bool {
            frequency.isDue(last: daysAgo.map { now.addingTimeInterval(-$0 * 86400) }, now: now, isLaunch: isLaunch)
        }
        #expect(isDue(.everyLaunch, daysAgo: 0))
        #expect(!isDue(.everyLaunch, daysAgo: 90, isLaunch: false))
        #expect(isDue(.weekly, daysAgo: nil))
        #expect(!isDue(.weekly, daysAgo: 6.9))
        #expect(isDue(.weekly, daysAgo: 7, isLaunch: false))
        #expect(!isDue(.monthly, daysAgo: 29))
        #expect(isDue(.monthly, daysAgo: 30))
        #expect(isDue(.monthly, daysAgo: -1))
        #expect(!isDue(.never, daysAgo: nil))
    }

    /// Installs from real archives. Whatever is wrong with one, the installed app has to stay as it was.
    @Test func replacesTheAppOnlyWithTheRightOne() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let installed = try makeApp(in: root.appending(path: "Applications"), version: "1.0")
        func version() -> String? {
            NSDictionary(contentsOf: installed.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
        }
        func install(
            _ name: String, identifier: String = "test.update", minimumSystem: String = "15.0", isTampered: Bool = false,
            sha256: String? = nil
        ) throws {
            let folder = root.appending(path: name)
            let app = try makeApp(in: folder, version: "2.0", identifier: identifier, minimumSystem: minimumSystem)
            if isTampered { try Data("x".utf8).write(to: app.appending(path: "Contents/Resources/file")) }
            let archive = root.appending(path: name + ".zip")
            try run("/usr/bin/ditto", "-c", "-k", "--keepParent", app.path, archive.path)
            let digest = SHA256.hash(data: try Data(contentsOf: archive)).map { String(format: "%02x", $0) }.joined()
            try UpdateInstaller.install(archive: archive, sha256: sha256 ?? digest, version: "2.0", over: installed)
        }

        #expect(throws: UpdateError.damagedDownload) { try install("checksum", sha256: "00") }
        #expect(throws: UpdateError.wrongApp) { try install("other", identifier: "test.other") }
        #expect(throws: UpdateError.damagedDownload) { try install("tampered", isTampered: true) }
        #expect(throws: UpdateError.needsNewerSystem("99.0")) { try install("system", minimumSystem: "99.0") }
        #expect(version() == "1.0")

        try install("right")
        #expect(version() == "2.0")
        try run("/usr/bin/codesign", "--verify", "--strict", installed.path)
        #expect(try FileManager.default.contentsOfDirectory(atPath: installed.deletingLastPathComponent().path) == ["Demo.app"])
    }

    private func makeApp(
        in folder: URL, version: String, identifier: String = "test.update", minimumSystem: String = "15.0"
    ) throws -> URL {
        let app = folder.appending(path: "Demo.app")
        for path in ["MacOS", "Resources"] {
            try FileManager.default.createDirectory(
                at: app.appending(path: "Contents/\(path)"), withIntermediateDirectories: true)
        }
        let info: NSDictionary = [
            "CFBundleExecutable": "Demo", "CFBundleIdentifier": identifier, "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": version, "LSMinimumSystemVersion": minimumSystem,
        ]
        try info.write(to: app.appending(path: "Contents/Info.plist"))
        try FileManager.default.copyItem(
            at: URL(filePath: "/usr/bin/true"), to: app.appending(path: "Contents/MacOS/Demo"))
        try run("/usr/bin/codesign", "--force", "--sign", "-", app.path)
        return app
    }
}

func run(_ path: String, _ arguments: String...) throws {
    let process = Process()
    process.executableURL = URL(filePath: path)
    process.arguments = arguments
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    try #require(process.terminationStatus == 0, "\(path) \(arguments)")
}
