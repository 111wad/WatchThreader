import Foundation

/// Turns the kernel's running totals into per-interval figures for one app.
///
/// An app is every process whose executable is inside its bundle, plus every process macOS holds
/// one of those responsible for. That covers browser tabs, XPC services and command-line tools it starts.
public struct Sampler<System: SystemReading> {
    public struct Tick: Sendable {
        /// Seconds since the first reading, not counting sleep.
        public var elapsed: Double
        /// Nil on the first reading, which is only a starting point, and while the app is not running.
        public var sample: Sample?
    }

    private struct Identity {
        var path: String?
        var responsible: pid_t
        /// A process can still show its parent's path if it is caught between fork and exec,
        /// so the identity is read again the second time the process is seen.
        var isConfirmed: Bool
    }

    private let system: System
    private let bundlePrefix: String

    private var origin: UInt64?
    private var lastReading: UInt64 = 0
    private var identities: [pid_t: Identity] = [:]
    private var usages: [pid_t: ProcessUsage] = [:]
    private var gpuTimes: [UInt64: UInt64] = [:]
    private var gpuJoules: Double?

    /// - Parameter bundlePath: Path of the .app with symbolic links resolved, as the kernel reports it.
    public init(system: System, bundlePath: String) {
        self.system = system
        bundlePrefix = bundlePath.hasSuffix("/") ? bundlePath : bundlePath + "/"
    }

    public mutating func read() -> Tick {
        let now = system.now()
        let isFirst = origin == nil
        let start = origin ?? now
        origin = start

        let seconds = Double(now - (isFirst ? now : lastReading)) / 1e9
        lastReading = now

        let members = appProcesses()
        let processes = readProcesses(members, recordingStart: start)
        let gpu = readGPU(members, isFirst: isFirst)

        let elapsed = Double(now - start) / 1e9
        guard seconds > 0, processes.count > 0 else { return Tick(elapsed: elapsed, sample: nil) }

        let used = processes.used
        return Tick(elapsed: elapsed, sample: Sample(
            time: elapsed,
            interval: seconds,
            cpuPercent: Double(used.cpuNanoseconds) / 1e9 / seconds * 100,
            // Work on different GPU units can overlap and add up to slightly more than real time.
            gpuPercent: min(gpu.appSeconds / seconds * 100, 100),
            memoryBytes: used.footprintBytes,
            cpuWatts: Double(used.energyNanojoules) / 1e9 / seconds,
            gpuWatts: gpu.appJoules.map { $0 / seconds },
            diskReadBytes: used.diskReadBytes,
            diskWrittenBytes: used.diskWrittenBytes,
            idleWakeups: used.idleWakeups,
            processCount: processes.count))
    }

    private mutating func appProcesses() -> Set<pid_t> {
        var current: [pid_t: Identity] = [:]
        for pid in system.processIDs() where pid > 0 {
            if let known = identities[pid], known.isConfirmed {
                current[pid] = known
            } else {
                current[pid] = Identity(
                    path: system.executablePath(of: pid),
                    responsible: system.responsiblePID(for: pid),
                    isConfirmed: identities[pid] != nil)
            }
        }
        identities = current

        var inBundle: Set<pid_t> = []
        for (pid, identity) in current where identity.path?.hasPrefix(bundlePrefix) == true {
            inBundle.insert(pid)
        }
        guard !inBundle.isEmpty else { return [] }
        var members = inBundle
        for (pid, identity) in current where inBundle.contains(identity.responsible) {
            members.insert(pid)
        }
        return members
    }

    private mutating func readProcesses(
        _ members: Set<pid_t>, recordingStart: UInt64
    ) -> (used: ProcessUsage, count: Int) {
        var used = ProcessUsage(startTime: 0)
        var current: [pid_t: ProcessUsage] = [:]
        for pid in members {
            guard let usage = system.usage(of: pid) else { continue }
            current[pid] = usage
            used.footprintBytes += usage.footprintBytes

            let before: ProcessUsage
            if let previous = usages[pid], previous.startTime == usage.startTime {
                before = previous
            } else if usage.startTime >= recordingStart {
                before = ProcessUsage(startTime: usage.startTime)  // Born during the recording: all of it counts.
            } else {
                continue  // Older than the recording: this reading is its starting point.
            }
            used.cpuNanoseconds += usage.cpuNanoseconds.increase(from: before.cpuNanoseconds)
            used.energyNanojoules += usage.energyNanojoules.increase(from: before.energyNanojoules)
            used.diskReadBytes += usage.diskReadBytes.increase(from: before.diskReadBytes)
            used.diskWrittenBytes += usage.diskWrittenBytes.increase(from: before.diskWrittenBytes)
            used.idleWakeups += usage.idleWakeups.increase(from: before.idleWakeups)
        }
        usages = current
        return (used, current.count)
    }

    private mutating func readGPU(
        _ members: Set<pid_t>, isFirst: Bool
    ) -> (appSeconds: Double, appJoules: Double?) {
        var app: UInt64 = 0
        var everyone: UInt64 = 0
        var current: [UInt64: UInt64] = [:]
        for client in system.gpuClients() {
            current[client.id] = client.gpuNanoseconds
            guard !isFirst else { continue }
            // Every client is tracked, so one not seen before was created during this interval.
            let time = client.gpuNanoseconds.increase(from: gpuTimes[client.id] ?? 0)
            everyone += time
            if members.contains(client.pid) { app += time }
        }
        gpuTimes = current

        let joules = system.gpuEnergyJoules()
        defer { gpuJoules = joules }
        guard let joules, let before = gpuJoules else { return (Double(app) / 1e9, nil) }
        let share = everyone > 0 ? Double(app) / Double(everyone) : 0
        return (Double(app) / 1e9, max(joules - before, 0) * share)
    }
}

extension UInt64 {
    /// Totals can go down when a GPU queue closes. That counts as no use, not as a huge number.
    fileprivate func increase(from earlier: UInt64) -> UInt64 { self > earlier ? self - earlier : 0 }
}
