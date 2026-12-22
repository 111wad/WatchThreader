import Darwin
import Foundation
import IOKit

/// Running totals the kernel keeps for one process.
public struct ProcessUsage: Sendable, Equatable {
    /// Nanoseconds, on the same clock as `SystemReading.now()`.
    public var startTime: UInt64
    public var cpuNanoseconds: UInt64 = 0
    public var energyNanojoules: UInt64 = 0
    public var footprintBytes: UInt64 = 0
    public var diskReadBytes: UInt64 = 0
    public var diskWrittenBytes: UInt64 = 0
    public var idleWakeups: UInt64 = 0
}

/// One connection between a process and the GPU driver.
public struct GPUClient: Sendable, Equatable {
    public var id: UInt64
    public var pid: pid_t
    public var gpuNanoseconds: UInt64
}

/// Everything the sampler needs from macOS, so tests can replace it.
public protocol SystemReading {
    /// Nanoseconds the Mac has been awake.
    func now() -> UInt64
    func processIDs() -> [pid_t]
    func executablePath(of pid: pid_t) -> String?
    /// The app macOS holds accountable for a process, such as Safari for its web content processes.
    func responsiblePID(for pid: pid_t) -> pid_t
    func usage(of pid: pid_t) -> ProcessUsage?
    func gpuClients() -> [GPUClient]
    /// Joules used by the whole GPU so far, or nil if the Mac does not report them.
    func gpuEnergyJoules() -> Double?
}

/// Reads the kernel's own counters. Needs no root and no helper process, and nothing is injected into the measured app.
public final class LiveSystem: SystemReading {
    private typealias ResponsiblePID = @convention(c) (pid_t) -> pid_t

    private let nanosecondsPerTick: Double
    private let responsiblePIDFunction: ResponsiblePID?
    private let gpuEnergyMeter = GPUEnergyMeter()
    private var pidBuffer = [pid_t](repeating: 0, count: 4096)
    private var pathBuffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
    private var gpuClientOwners: [UInt64: pid_t] = [:]

    public init() {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        nanosecondsPerTick = Double(timebase.numer) / Double(timebase.denom)

        // Private but exported by libSystem. Looked up at run time so that a macOS without it
        // only loses helper processes that live outside the app bundle.
        let everyLoadedLibrary = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
        responsiblePIDFunction = dlsym(everyLoadedLibrary, "responsibility_get_pid_responsible_for_pid")
            .map { unsafeBitCast($0, to: ResponsiblePID.self) }
    }

    public func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

    public func processIDs() -> [pid_t] {
        while true {
            let capacity = pidBuffer.count
            let count = Int(proc_listallpids(&pidBuffer, Int32(capacity * MemoryLayout<pid_t>.stride)))
            if count < capacity { return Array(pidBuffer.prefix(max(count, 0))) }
            pidBuffer = [pid_t](repeating: 0, count: capacity * 2)
        }
    }

    public func executablePath(of pid: pid_t) -> String? {
        let length = Int(proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count)))
        return length > 0 ? String(decoding: pathBuffer.prefix(length), as: UTF8.self) : nil
    }

    public func responsiblePID(for pid: pid_t) -> pid_t { responsiblePIDFunction?(pid) ?? pid }

    public func usage(of pid: pid_t) -> ProcessUsage? {
        var info = rusage_info_v6()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
            }
        }
        guard result == 0 else { return nil }
        return ProcessUsage(
            startTime: nanoseconds(info.ri_proc_start_abstime),
            cpuNanoseconds: nanoseconds(info.ri_user_time + info.ri_system_time),
            energyNanojoules: info.ri_energy_nj,
            footprintBytes: info.ri_phys_footprint,
            diskReadBytes: info.ri_diskio_bytesread,
            diskWrittenBytes: info.ri_diskio_byteswritten,
            idleWakeups: info.ri_pkg_idle_wkups)
    }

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

    public func gpuEnergyJoules() -> Double? { gpuEnergyMeter?.joules() }

    private func nanoseconds(_ ticks: UInt64) -> UInt64 { UInt64(Double(ticks) * nanosecondsPerTick) }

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
}
