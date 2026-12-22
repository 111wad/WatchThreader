import CryptoKit
import Foundation
import Security

/// Replaces an installed app with the one in a release.
public enum UpdateInstaller {
    /// Afterwards the app has to be opened again, because the running copy is still the old one.
    public static func install(_ release: Release, over app: URL) async throws {
        guard let archive = release.archive else { throw UpdateError.nothingToInstall }
        guard canReplace(app) else { throw UpdateError.cannotWrite }

        let (file, response) = try await URLSession(configuration: .ephemeral).download(from: archive.url)
        defer { try? FileManager.default.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.noAnswer }
        try install(archive: file, sha256: archive.sha256, version: release.version, over: app)
    }

    static func install(archive: URL, sha256: String, version: String, over app: URL) throws {
        let digest = SHA256.hash(data: try Data(contentsOf: archive, options: .mappedIfSafe))
        guard digest.map({ String(format: "%02x", $0) }).joined() == sha256 else { throw UpdateError.damagedDownload }

        // On the same disk as the app, so that the exchange at the end is one step that cannot stop halfway.
        let files = FileManager.default
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: folder) }

        // A disk image would not do. macOS asks the user for permission before an app can read a mounted volume.
        try unpack(archive, to: folder)
        let new = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .first { $0.pathExtension == "app" }
        guard let new else { throw UpdateError.wrongApp }
        try check(new, isVersion: version, of: app)

        do {
            _ = try files.replaceItemAt(app, withItemAt: new, options: .usingNewMetadataOnly)
        } catch {
            throw UpdateError.cannotWrite
        }
    }

    /// False for an app opened straight from a download or a disk image, which macOS runs from a read-only place.
    private static func canReplace(_ app: URL) -> Bool {
        FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path)
            && FileManager.default.isWritableFile(atPath: app.path)
    }

    private static func check(_ new: URL, isVersion version: String, of app: URL) throws {
        // Read from the files, because `Bundle` remembers what was at a path before.
        func info(_ app: URL) -> [String: Any] {
            let data = try? Data(contentsOf: app.appending(path: "Contents/Info.plist"))
            return data.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any] ?? [:]
        }
        let (oldInfo, newInfo) = (info(app), info(new))
        guard let identifier = newInfo["CFBundleIdentifier"] as? String, identifier == oldInfo["CFBundleIdentifier"] as? String,
              newInfo["CFBundleShortVersionString"] as? String == version
        else { throw UpdateError.wrongApp }

        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCreateWithPath(new as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
        else { throw UpdateError.damagedDownload }

        if let needed = newInfo["LSMinimumSystemVersion"] as? String {
            let parts = needed.split(separator: ".").map { Int($0) ?? 0 } + [0, 0, 0]
            let system = OperatingSystemVersion(majorVersion: parts[0], minorVersion: parts[1], patchVersion: parts[2])
            guard ProcessInfo.processInfo.isOperatingSystemAtLeast(system) else {
                throw UpdateError.needsNewerSystem(needed)
            }
        }
    }

    private static func unpack(_ archive: URL, to folder: URL) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", archive.path, folder.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError.damagedDownload }
    }
}
