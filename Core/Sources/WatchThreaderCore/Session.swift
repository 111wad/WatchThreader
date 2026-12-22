import Foundation

/// The app being measured.
public struct Target: Codable, Sendable, Hashable {
    public var name: String
    public var bundleID: String?
    public var version: String?
    public var path: String

    public init(name: String, bundleID: String?, version: String?, path: String) {
        self.name = name
        self.bundleID = bundleID
        self.version = version
        self.path = path
    }

    /// The path as the kernel reports it for running processes.
    var resolvedPath: String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}

/// The Mac a recording was made on. Without it two recordings cannot be compared fairly.
public struct Machine: Codable, Sendable, Equatable {
    public var chip: String
    public var coreCount: Int
    public var memoryBytes: UInt64
    public var systemVersion: String

    public static let current: Machine = {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var brand = [UInt8](repeating: 0, count: size)
        sysctlbyname("machdep.cpu.brand_string", &brand, &size, nil, 0)
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return Machine(
            chip: String(decoding: brand.prefix(while: { $0 != 0 }), as: UTF8.self),
            coreCount: ProcessInfo.processInfo.processorCount,
            memoryBytes: ProcessInfo.processInfo.physicalMemory,
            systemVersion: "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)")
    }()
}

public struct Session: Codable, Sendable, Identifiable, Equatable {
    /// Goes up when the summary changes. The summary of an older recording is computed again from its samples.
    /// 1: version 0.1, with another CPU scale. 2: network and chip temperature. 3: battery temperature.
    static let currentFormat = 3

    var format = Session.currentFormat
    public var id: UUID
    public var target: Target
    public var machine: Machine
    public var startedAt: Date
    /// Nil if WatchThreader closed unexpectedly during the recording.
    public var endedAt: Date?
    /// Requested seconds between samples.
    public var interval: Double
    public var summary = Summary()
}

extension Session {
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        format = try values.decodeIfPresent(Int.self, forKey: .format) ?? 1
        id = try values.decode(UUID.self, forKey: .id)
        target = try values.decode(Target.self, forKey: .target)
        machine = try values.decode(Machine.self, forKey: .machine)
        startedAt = try values.decode(Date.self, forKey: .startedAt)
        endedAt = try values.decodeIfPresent(Date.self, forKey: .endedAt)
        interval = try values.decode(Double.self, forKey: .interval)
        if format == Self.currentFormat { summary = try values.decode(Summary.self, forKey: .summary) }
    }
}

/// Keeps each recording in its own folder: `session.json` describes it and `samples.csv` holds the data.
public struct SessionStore: Sendable {
    public let directory: URL

    public init(directory: URL = .applicationSupportDirectory.appending(path: "WatchThreader/Sessions")) {
        self.directory = directory
    }

    public func folder(of id: UUID) -> URL { directory.appending(path: id.uuidString, directoryHint: .isDirectory) }
    public func samplesFile(of id: UUID) -> URL { folder(of: id).appending(path: "samples.csv") }
    private func infoFile(of id: UUID) -> URL { folder(of: id).appending(path: "session.json") }

    /// Newest first.
    public func sessions() -> [Session] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.compactMap(UUID.init(uuidString:)).compactMap(session).sorted { $0.startedAt > $1.startedAt }
    }

    private func session(_ id: UUID) -> Session? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: infoFile(of: id)),
              var session = try? decoder.decode(Session.self, from: data)
        else { return nil }
        if session.endedAt == nil || session.format != Session.currentFormat {
            session.summary = Summary()
            samples(of: session).forEach { session.summary.add($0) }
        }
        return session
    }

    public func samples(of session: Session) -> [Sample] {
        guard let text = try? String(contentsOf: samplesFile(of: session.id), encoding: .utf8) else { return [] }
        return SampleTable.samples(in: text, coreCount: session.machine.coreCount)
    }

    public func delete(_ id: UUID) throws { try FileManager.default.removeItem(at: folder(of: id)) }

    func save(_ session: Session) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: folder(of: session.id), withIntermediateDirectories: true)
        try encoder.encode(session).write(to: infoFile(of: session.id), options: .atomic)
    }
}
