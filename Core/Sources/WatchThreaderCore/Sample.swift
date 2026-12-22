import Foundation

/// What the measured app used during one sampling interval, all its processes added up.
///
/// A figure is nil if its module is off or if the Mac does not report it.
public struct Sample: Sendable, Equatable {
    /// Seconds since the recording started. Time the Mac spent asleep is not counted.
    public var time: Double
    /// Real length of the interval, in seconds. Rates use this, not the requested interval.
    public var interval: Double
    /// 100 means every core of the Mac was busy.
    public var cpuPercent: Double?
    /// 100 means the whole GPU was busy.
    public var gpuPercent: Double?
    /// Physical footprint, the figure Activity Monitor shows as "Memory".
    public var memoryBytes: UInt64?
    public var cpuWatts: Double?
    /// GPU power split by each app's share of GPU time.
    public var gpuWatts: Double?
    public var networkReceivedBytes: UInt64?
    public var networkSentBytes: UInt64?
    /// °C, for the whole Mac.
    public var cpuTemperature: Double?
    public var gpuTemperature: Double?
    /// Nil on a Mac without a battery.
    public var batteryTemperature: Double?
    public var diskReadBytes: UInt64 = 0
    public var diskWrittenBytes: UInt64 = 0
    public var idleWakeups: UInt64 = 0
    public var processCount = 1

    public var watts: Double? { cpuWatts.map { $0 + (gpuWatts ?? 0) } }
    public var receivedBytesPerSecond: Double? { networkReceivedBytes.map { Double($0) / interval } }
    public var sentBytesPerSecond: Double? { networkSentBytes.map { Double($0) / interval } }
}

/// Reads and writes `samples.csv`. Columns are found by name, so files from other versions can be read.
struct SampleTable {
    private enum Column: String, CaseIterable {
        case time = "time_s"
        case interval = "interval_s"
        case cpu = "cpu_percent_of_mac"
        case gpu = "gpu_percent"
        case memory = "memory_bytes"
        case cpuWatts = "cpu_watts"
        case gpuWatts = "gpu_watts"
        case received = "network_received_bytes"
        case sent = "network_sent_bytes"
        case cpuTemperature = "cpu_temperature_c"
        case gpuTemperature = "gpu_temperature_c"
        case batteryTemperature = "battery_temperature_c"
        case diskRead = "disk_read_bytes"
        case diskWritten = "disk_written_bytes"
        case wakeups = "idle_wakeups"
        case processes = "processes"
    }

    /// Version 0.1 stored the CPU so that 100 meant one core.
    private static let oldCPUColumn = "cpu_percent"

    static let header = Column.allCases.map(\.rawValue).joined(separator: ",")

    static func row(_ sample: Sample) -> String {
        func number(_ value: Double?) -> String {
            value.map { String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? ""
        }
        func integer(_ value: UInt64?) -> String { value.map(String.init) ?? "" }

        return Column.allCases.map { column in
            switch column {
            case .time: number(sample.time)
            case .interval: number(sample.interval)
            case .cpu: number(sample.cpuPercent)
            case .gpu: number(sample.gpuPercent)
            case .memory: integer(sample.memoryBytes)
            case .cpuWatts: number(sample.cpuWatts)
            case .gpuWatts: number(sample.gpuWatts)
            case .received: integer(sample.networkReceivedBytes)
            case .sent: integer(sample.networkSentBytes)
            case .cpuTemperature: number(sample.cpuTemperature)
            case .gpuTemperature: number(sample.gpuTemperature)
            case .batteryTemperature: number(sample.batteryTemperature)
            case .diskRead: integer(sample.diskReadBytes)
            case .diskWritten: integer(sample.diskWrittenBytes)
            case .wakeups: integer(sample.idleWakeups)
            case .processes: String(sample.processCount)
            }
        }.joined(separator: ",")
    }

    /// Rows that are incomplete, such as one cut short by a crash, are skipped.
    static func samples(in text: String, coreCount: Int) -> [Sample] {
        let lines = text.split(separator: "\n")
        guard let names = lines.first?.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        else { return [] }
        let positions = Column.allCases.map { names.firstIndex(of: $0.rawValue) }
        let positionOf = Dictionary(uniqueKeysWithValues: zip(Column.allCases, positions))
        let oldCPUPosition = names.firstIndex(of: oldCPUColumn)

        return lines.dropFirst().compactMap { line in
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count == names.count else { return nil }
            func field(_ column: Column) -> Substring? { positionOf[column].flatMap { $0 }.map { fields[$0] } }
            func number(_ column: Column) -> Double? { field(column).flatMap { Double($0) } }
            func integer(_ column: Column) -> UInt64? { field(column).flatMap { UInt64($0) } }

            let oldCPU = oldCPUPosition.flatMap { Double(fields[$0]) }.map { $0 / Double(coreCount) }
            guard let time = number(.time), let interval = number(.interval) else { return nil }
            return Sample(
                time: time, interval: interval, cpuPercent: number(.cpu) ?? oldCPU, gpuPercent: number(.gpu),
                memoryBytes: integer(.memory), cpuWatts: number(.cpuWatts), gpuWatts: number(.gpuWatts),
                networkReceivedBytes: integer(.received), networkSentBytes: integer(.sent),
                cpuTemperature: number(.cpuTemperature), gpuTemperature: number(.gpuTemperature),
                batteryTemperature: number(.batteryTemperature),
                diskReadBytes: integer(.diskRead) ?? 0, diskWrittenBytes: integer(.diskWritten) ?? 0,
                idleWakeups: integer(.wakeups) ?? 0, processCount: integer(.processes).map(Int.init) ?? 1)
        }
    }
}
