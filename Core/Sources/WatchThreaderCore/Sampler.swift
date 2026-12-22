import Foundation

/// Turns the kernel's running totals into per-interval figures for one app.
///
/// An app is every process whose executable is inside its bundle, every process macOS holds one of those
/// responsible for, and everything else they started.
public struct Sampler<System: SystemReading> {
    public struct Tick: Sendable {
        /// Seconds since the first reading, not counting sleep.
        public var elapsed: Double
        /// Nil on the first reading, which is only a starting point, and while the app is not running.
        public var sample: Sample?
    }

    /// Something the kernel keeps totals for.
    private enum Counter: Hashable {
        /// Preferred, because it includes processes that start and end between two readings.
        case coalition(UInt64)
        /// For an app that shares its coalition with others, such as one started from a terminal.
        case process(pid_t, uniqueID: UInt64)
    }

    /// The highest numbers in use at the start of the recording. Anything above was created during it.
    private struct Start {
        var time: UInt64
        var coalition: UInt64
        var uniqueID: UInt64
    }

    /// Temperature changes slowly, so it does not need every reading.
    private static var secondsBetweenTemperatures: Double { 2 }

    private let system: System
    private let bundlePrefix: String
    private let coreCount: Int
    private let modules: Set<Module>

    private var start: Start?
    private var lastReading: UInt64 = 0

    private var pids: [pid_t] = []
    private var identities: [pid_t: ProcessIdentity] = [:]
    /// A process can still show its parent's path if it is caught between fork and exec,
    /// so its identity is read again the second time it is seen.
    private var unconfirmed: Set<pid_t> = []
    private var members: Set<pid_t> = []
    /// Whether each coalition with processes of the app belongs to it entirely. Decided once,
    /// because switching to the other kind of counter would count the same use twice.
    private var ownsCoalition: [UInt64: Bool] = [:]

    private var totals: [Counter: ResourceTotals] = [:]
    private var gpuTimes: [UInt64: UInt64] = [:]
    private var gpuJoules: Double?
    private var temperatures = Temperatures()
    private var lastTemperatureReading: UInt64?

    /// - Parameters:
    ///   - bundlePath: Path of the .app with symbolic links resolved, as the kernel reports it.
    ///   - coreCount: Cores that make up 100% of the CPU.
    public init(system: System, bundlePath: String, coreCount: Int, modules: Set<Module> = .all) {
        self.system = system
        self.modules = modules
        self.coreCount = coreCount
        bundlePrefix = bundlePath.hasSuffix("/") ? bundlePath : bundlePath + "/"
    }

    public mutating func read() -> Tick {
        let previousMembers = members
        findMembers()

        // The clock is read right before the counters. Finding processes takes longer some times than others.
        let now = system.now()
        let isFirst = start == nil
        let start = self.start ?? Start(
            time: now, coalition: identities.values.map(\.coalition).max() ?? 0,
            uniqueID: identities.values.map(\.uniqueID).max() ?? 0)
        self.start = start
        let seconds = isFirst ? 0 : Double(now - lastReading) / 1e9
        lastReading = now

        let used = readTotals(since: start)
        let gpu = modules.needsGPUTime ? readGPU(isFirst: isFirst) : (appSeconds: 0, appJoules: nil)
        let network = modules.contains(.network) ? readNetwork(previousMembers: previousMembers) : nil
        if modules.contains(.temperature) { readTemperatures(at: now) }

        let elapsed = Double(now - start.time) / 1e9
        guard seconds > 0, !members.isEmpty else { return Tick(elapsed: elapsed, sample: nil) }

        func ifOn<Value>(_ module: Module, _ value: Value?) -> Value? { modules.contains(module) ? value : nil }
        return Tick(elapsed: elapsed, sample: Sample(
            time: elapsed,
            interval: seconds,
            cpuPercent: ifOn(.cpu, Double(used.cpuNanoseconds) / 1e9 / seconds / Double(coreCount) * 100),
            // The driver can post slightly more than one interval's work at once.
            gpuPercent: ifOn(.gpu, min(gpu.appSeconds / seconds * 100, 100)),
            memoryBytes: ifOn(.memory, used.footprintBytes),
            cpuWatts: ifOn(.power, Double(used.energyNanojoules) / 1e9 / seconds),
            gpuWatts: ifOn(.power, gpu.appJoules.map { $0 / seconds }),
            networkReceivedBytes: network?.received,
            networkSentBytes: network?.sent,
            cpuTemperature: temperatures.cpu,
            gpuTemperature: temperatures.gpu,
            batteryTemperature: temperatures.battery,
            diskReadBytes: used.diskReadBytes,
            diskWrittenBytes: used.diskWrittenBytes,
            idleWakeups: used.idleWakeups,
            processCount: members.count))
    }

    // MARK: Which processes belong to the app

    private mutating func findMembers() {
        let current = system.processIDs().filter { $0 > 0 }
        if current == pids && unconfirmed.isEmpty { return }
        pids = current

        var identities: [pid_t: ProcessIdentity] = [:]
        identities.reserveCapacity(current.count)
        var seenOnce: Set<pid_t> = []
        for pid in current {
            if let known = self.identities[pid], !unconfirmed.contains(pid) {
                identities[pid] = known
            } else {
                if self.identities[pid] == nil { seenOnce.insert(pid) }
                identities[pid] = system.identity(of: pid)
            }
        }
        self.identities = identities
        unconfirmed = seenOnce

        var inBundle: Set<pid_t> = []
        for (pid, identity) in identities where identity.path?.hasPrefix(bundlePrefix) == true {
            inBundle.insert(pid)
        }
        members = inBundle
        guard !inBundle.isEmpty else { return }
        for (pid, identity) in identities where inBundle.contains(identity.responsiblePID) { members.insert(pid) }

        for coalition in Set(members.compactMap { identities[$0]?.coalition }) where ownsCoalition[coalition] == nil {
            // The oldest process is the one the coalition was created for.
            let oldest = identities.lazy.filter { $0.value.coalition == coalition }
                .min { $0.value.uniqueID < $1.value.uniqueID }?.key
            ownsCoalition[coalition] =
                oldest.map(members.contains) == true && system.totals(ofCoalition: coalition) != nil
        }
        for (pid, identity) in identities where ownsCoalition[identity.coalition] == true { members.insert(pid) }
    }

    // MARK: Reading the counters

    private mutating func readTotals(since start: Start) -> ResourceTotals {
        var counters: Set<Counter> = []
        for pid in members {
            guard let identity = identities[pid] else { continue }
            counters.insert(
                ownsCoalition[identity.coalition] == true
                    ? .coalition(identity.coalition) : .process(pid, uniqueID: identity.uniqueID))
        }

        var used = ResourceTotals()
        var current: [Counter: ResourceTotals] = [:]
        // Counters of the previous reading are read once more, for what was used just before the last process ended.
        for counter in counters.union(totals.keys) {
            let total: ResourceTotals?
            let isNew: Bool
            switch counter {
            case .coalition(let id):
                total = system.totals(ofCoalition: id)
                isNew = id > start.coalition
            case .process(let pid, let uniqueID):
                total = counters.contains(counter) ? system.totals(ofProcess: pid) : nil
                isNew = uniqueID > start.uniqueID
            }
            guard let total else { continue }
            if counters.contains(counter) { current[counter] = total }
            used.footprintBytes += total.footprintBytes

            // What was used before the recording does not count.
            guard let before = totals[counter] ?? (isNew ? ResourceTotals() : nil) else { continue }
            used.cpuNanoseconds += total.cpuNanoseconds.increase(from: before.cpuNanoseconds)
            used.energyNanojoules += total.energyNanojoules.increase(from: before.energyNanojoules)
            used.diskReadBytes += total.diskReadBytes.increase(from: before.diskReadBytes)
            used.diskWrittenBytes += total.diskWrittenBytes.increase(from: before.diskWrittenBytes)
            used.idleWakeups += total.idleWakeups.increase(from: before.idleWakeups)
        }
        totals = current
        return used
    }

    private mutating func readGPU(isFirst: Bool) -> (appSeconds: Double, appJoules: Double?) {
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

        let joules = modules.contains(.power) ? system.gpuEnergyJoules() : nil
        defer { gpuJoules = joules }
        guard let joules, let before = gpuJoules else { return (Double(app) / 1e9, nil) }
        // The kernel's own split by app gives the same result, but arrives up to a second late.
        let share = everyone > 0 ? Double(app) / Double(everyone) : 0
        return (Double(app) / 1e9, max(joules - before, 0) * share)
    }

    private func readNetwork(previousMembers: Set<pid_t>) -> (received: UInt64, sent: UInt64)? {
        guard let uses = system.networkUse() else { return nil }
        var received: UInt64 = 0
        var sent: UInt64 = 0
        for use in uses
        where members.contains(use.pid) || previousMembers.contains(use.pid) || ownsCoalition[use.coalition] == true {
            received += use.receivedBytes
            sent += use.sentBytes
        }
        return (received, sent)
    }

    private mutating func readTemperatures(at now: UInt64) {
        if let last = lastTemperatureReading, Double(now - last) / 1e9 < Self.secondsBetweenTemperatures { return }
        lastTemperatureReading = now
        temperatures = system.temperatures()
    }
}
