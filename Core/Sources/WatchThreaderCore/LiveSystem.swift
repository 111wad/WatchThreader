import Darwin
import Foundation
import IOKit

/// Reads the kernel's own counters. Needs no root and no helper process, and nothing is injected into the measured app.
///
/// Several of these interfaces are private. They are looked up at run time, so a macOS that lacks one
/// loses that figure or some of its precision, but the app still works.
public final class LiveSystem: SystemReading {
    private typealias ResponsiblePID = @convention(c) (pid_t) -> pid_t
    private typealias CoalitionUsage = @convention(c) (UInt64, UnsafeMutablePointer<UInt64>, Int) -> Int32

    /// Positions in the kernel's `coalition_resource_usage`, where every field is a 64-bit integer.
    /// See osfmk/mach/coalition.h in Apple's xnu sources. New versions only add fields at the end.
    private enum CoalitionField {
        static let cpuTime = 3, idleWakeups = 5, diskRead = 6, diskWritten = 7, energy = 11, footprint = 40
        static let count = 41
    }

    private let nanosecondsPerTick: Double
    private let responsiblePID: ResponsiblePID?
    private let coalitionUsage: CoalitionUsage?
    private let gpuEnergyMeter: GPUEnergyMeter?
    private let networkMeter: NetworkMeter?
    private let temperatureMeter: TemperatureMeter?

    private var pidBuffer = [pid_t](repeating: 0, count: 4096)
    private var pathBuffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
    private var gpuClientOwners: [UInt64: pid_t] = [:]

    /// Only sets up what the modules need. The network statistics, for one, cost something just by being on.
    public init(modules: Set<Module> = .all) {
        gpuEnergyMeter = modules.contains(.power) ? GPUEnergyMeter() : nil
        networkMeter = modules.contains(.network) ? NetworkMeter(coalition: Self.coalition) : nil
        temperatureMeter = modules.contains(.temperature) ? TemperatureMeter() : nil

        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        nanosecondsPerTick = Double(timebase.numer) / Double(timebase.denom)

        func function<T>(_ name: String, as type: T.Type) -> T? {
            let everyLoadedLibrary = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
            return dlsym(everyLoadedLibrary, name).map { unsafeBitCast($0, to: type) }
        }
        responsiblePID = function("responsibility_get_pid_responsible_for_pid", as: ResponsiblePID.self)
        coalitionUsage = function("coalition_info_resource_usage", as: CoalitionUsage.self)
    }

    public func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

    // MARK: Processes

    public func processIDs() -> [pid_t] {
        while true {
            let capacity = pidBuffer.count
            let count = Int(proc_listallpids(&pidBuffer, Int32(capacity * MemoryLayout<pid_t>.stride)))
            if count < capacity { return Array(pidBuffer.prefix(max(count, 0))) }
            pidBuffer = [pid_t](repeating: 0, count: capacity * 2)
        }
    }

    public func identity(of pid: pid_t) -> ProcessIdentity {
        let length = Int(proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count)))
        let uniqueIdentifierInfo: Int32 = 17  // PROC_PIDUNIQIDENTIFIERINFO: a 16-byte UUID, then the unique ID.
        return ProcessIdentity(
            path: length > 0 ? String(decoding: pathBuffer.prefix(length), as: UTF8.self) : nil,
            responsiblePID: responsiblePID?(pid) ?? pid,
            coalition: Self.coalition(of: pid),
            uniqueID: Self.info(uniqueIdentifierInfo, of: pid, fields: 7)?[2] ?? 0)
    }

    /// 0 if the process has ended.
    private static func coalition(of pid: pid_t) -> UInt64 {
        let coalitionInfo: Int32 = 20  // PROC_PIDCOALITIONINFO: the resource coalition comes first.
        return info(coalitionInfo, of: pid, fields: 5)?[0] ?? 0
    }

    private static func info(_ flavor: Int32, of pid: pid_t, fields: Int) -> [UInt64]? {
        var buffer = [UInt64](repeating: 0, count: fields)
        let size = Int32(fields * MemoryLayout<UInt64>.stride)
        return proc_pidinfo(pid, flavor, 0, &buffer, size) == size ? buffer : nil
    }

    public func totals(ofProcess pid: pid_t) -> ResourceTotals? {
        var info = rusage_info_v6()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
            }
        }
        guard result == 0 else { return nil }
        return ResourceTotals(
            cpuNanoseconds: nanoseconds(info.ri_user_time + info.ri_system_time),
            energyNanojoules: info.ri_energy_nj,
            footprintBytes: info.ri_phys_footprint,
            diskReadBytes: info.ri_diskio_bytesread,
            diskWrittenBytes: info.ri_diskio_byteswritten,
            idleWakeups: info.ri_pkg_idle_wkups)
    }

    public func totals(ofCoalition id: UInt64) -> ResourceTotals? {
        guard let coalitionUsage, id != 0 else { return nil }
        var fields = [UInt64](repeating: 0, count: CoalitionField.count)
        guard coalitionUsage(id, &fields, fields.count * MemoryLayout<UInt64>.stride) == 0 else { return nil }
        return ResourceTotals(
            cpuNanoseconds: nanoseconds(fields[CoalitionField.cpuTime]),
            energyNanojoules: fields[CoalitionField.energy],
            footprintBytes: fields[CoalitionField.footprint],
            diskReadBytes: fields[CoalitionField.diskRead],
            diskWrittenBytes: fields[CoalitionField.diskWritten],
            idleWakeups: fields[CoalitionField.idleWakeups])
    }

    private func nanoseconds(_ ticks: UInt64) -> UInt64 { UInt64(Double(ticks) * nanosecondsPerTick) }

    // MARK: GPU

    public func gpuEnergyJoules() -> Double? { gpuEnergyMeter?.joules() }

    public func gpuClients() -> [GPUClient] {
        var clients: [GPUClient] = []
        var owners: [UInt64: pid_t] = [:]
        var accelerators: io_iterator_t = 0
        IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &accelerators)
        defer { IOObjectRelease(accelerators) }

        forEachEntry(in: accelerators) { accelerator in
            var children: io_iterator_t = 0
            IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &children)
            defer { IOObjectRelease(children) }

            forEachEntry(in: children) { entry in
                var id: UInt64 = 0
                guard IORegistryEntryGetRegistryEntryID(entry, &id) == KERN_SUCCESS,
                      let queues = property("AppUsage", of: entry) as? [[String: Any]],
                      let pid = gpuClientOwners[id] ?? readOwner(of: entry)
                else { return }
                owners[id] = pid
                let time = queues.reduce(UInt64(0)) {
                    $0 + (($1["accumulatedGPUTime"] as? NSNumber)?.uint64Value ?? 0)
                }
                clients.append(GPUClient(id: id, pid: pid, gpuNanoseconds: time))
            }
        }
        gpuClientOwners = owners
        return clients
    }

    private func forEachEntry(in iterator: io_iterator_t, _ body: (io_object_t) -> Void) {
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            autoreleasepool { body(entry) }
            IOObjectRelease(entry)
        }
    }

    private func property(_ key: String, of entry: io_object_t) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    /// The driver writes the owner as "pid 420, WindowServer".
    private func readOwner(of entry: io_object_t) -> pid_t? {
        guard let creator = property("IOUserClientCreator", of: entry) as? String, creator.hasPrefix("pid ")
        else { return nil }
        return pid_t(creator.dropFirst(4).prefix(while: \.isNumber))
    }

    // MARK: Network and temperature

    public func networkUse() -> [NetworkUse]? { networkMeter?.newTraffic() }

    public func temperatures() -> Temperatures { temperatureMeter?.read() ?? Temperatures() }
}
