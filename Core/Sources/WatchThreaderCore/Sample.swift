import Foundation

/// What the measured app used during one sampling interval, all its processes added up.
public struct Sample: Sendable, Equatable {
    /// Seconds since the recording started. Time the Mac spent asleep is not counted.
    public var time: Double
    /// Real length of the interval, in seconds. Rates use this, not the requested interval.
    public var interval: Double
    /// 100 means one core fully busy, as in Activity Monitor.
    public var cpuPercent: Double
    /// 100 means the whole GPU was busy.
    public var gpuPercent: Double
    /// Physical footprint, the figure Activity Monitor shows as "Memory".
    public var memoryBytes: UInt64
    public var cpuWatts: Double
    /// Estimate: GPU power split by each app's share of GPU time. Nil if the Mac does not report GPU energy.
    public var gpuWatts: Double?
    public var diskReadBytes: UInt64
    public var diskWrittenBytes: UInt64
    public var idleWakeups: UInt64
    public var processCount: Int

    public init(
        time: Double, interval: Double, cpuPercent: Double, gpuPercent: Double, memoryBytes: UInt64,
        cpuWatts: Double, gpuWatts: Double?, diskReadBytes: UInt64 = 0, diskWrittenBytes: UInt64 = 0,
        idleWakeups: UInt64 = 0, processCount: Int = 1
    ) {
        self.time = time
        self.interval = interval
        self.cpuPercent = cpuPercent
        self.gpuPercent = gpuPercent
        self.memoryBytes = memoryBytes
        self.cpuWatts = cpuWatts
        self.gpuWatts = gpuWatts
        self.diskReadBytes = diskReadBytes
        self.diskWrittenBytes = diskWrittenBytes
        self.idleWakeups = idleWakeups
        self.processCount = processCount
    }

    public var watts: Double { cpuWatts + (gpuWatts ?? 0) }
}

extension Sample {
    static let csvHeader =
        "time_s,interval_s,cpu_percent,gpu_percent,memory_bytes,cpu_watts,gpu_watts,"
        + "disk_read_bytes,disk_written_bytes,idle_wakeups,processes"

    var csvRow: String {
        func number(_ value: Double) -> String {
            String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), value)
        }
        return [
            number(time), number(interval), number(cpuPercent), number(gpuPercent), String(memoryBytes),
            number(cpuWatts), gpuWatts.map(number) ?? "", String(diskReadBytes), String(diskWrittenBytes),
            String(idleWakeups), String(processCount),
        ].joined(separator: ",")
    }

    /// Returns nil for the header and for a row cut short by a crash.
    init?(csvRow: Substring) {
        let fields = csvRow.split(separator: ",", omittingEmptySubsequences: false)
        guard fields.count == 11,
              let time = Double(fields[0]), let interval = Double(fields[1]),
              let cpu = Double(fields[2]), let gpu = Double(fields[3]), let memory = UInt64(fields[4]),
              let cpuWatts = Double(fields[5]),
              let read = UInt64(fields[7]), let written = UInt64(fields[8]),
              let wakeups = UInt64(fields[9]), let processes = Int(fields[10])
        else { return nil }
        self.init(
            time: time, interval: interval, cpuPercent: cpu, gpuPercent: gpu, memoryBytes: memory,
            cpuWatts: cpuWatts, gpuWatts: Double(fields[6]), diskReadBytes: read, diskWrittenBytes: written,
            idleWakeups: wakeups, processCount: processes)
    }
}
