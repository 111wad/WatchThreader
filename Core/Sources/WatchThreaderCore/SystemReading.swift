import Foundation

/// Running totals the kernel keeps for a process or for a coalition.
public struct ResourceTotals: Sendable, Equatable {
    public var cpuNanoseconds: UInt64 = 0
    public var energyNanojoules: UInt64 = 0
    /// Current value, not a running total.
    public var footprintBytes: UInt64 = 0
    public var diskReadBytes: UInt64 = 0
    public var diskWrittenBytes: UInt64 = 0
    public var idleWakeups: UInt64 = 0
}

/// What does not change during the life of a process.
public struct ProcessIdentity: Sendable, Equatable {
    public var path: String?
    /// The app macOS holds accountable for the process, such as Safari for its web content processes.
    public var responsiblePID: pid_t
    /// The kernel puts an app and everything it starts in one coalition. Later coalitions have higher numbers.
    public var coalition: UInt64
    /// Unlike the process ID it is never reused. Later processes have higher numbers.
    public var uniqueID: UInt64
}

/// One connection between a process and the GPU driver.
public struct GPUClient: Sendable, Equatable {
    public var id: UInt64
    public var pid: pid_t
    public var gpuNanoseconds: UInt64
}

/// Bytes a process moved over the network since the previous reading.
public struct NetworkUse: Sendable, Equatable {
    public var pid: pid_t
    /// Known even if the process has already ended.
    public var coalition: UInt64
    public var receivedBytes: UInt64
    public var sentBytes: UInt64
}

/// In °C. Nil if the Mac has no such sensors.
public struct Temperatures: Sendable, Equatable {
    /// Average of the sensors in the cores.
    public var cpu: Double?
    public var gpu: Double?
    /// The hottest part of the battery. Nil on a Mac without one.
    public var battery: Double?
}

/// Everything the sampler needs from macOS, so tests can replace it.
public protocol SystemReading {
    /// Nanoseconds the Mac has been awake.
    func now() -> UInt64
    func processIDs() -> [pid_t]
    func identity(of pid: pid_t) -> ProcessIdentity
    func totals(ofProcess pid: pid_t) -> ResourceTotals?
    /// Includes the processes of the coalition that have already ended.
    func totals(ofCoalition id: UInt64) -> ResourceTotals?
    func gpuClients() -> [GPUClient]
    /// Joules used by the whole GPU so far, or nil if the Mac does not report them.
    func gpuEnergyJoules() -> Double?
    /// Nil if the Mac does not report it.
    func networkUse() -> [NetworkUse]?
    func temperatures() -> Temperatures
}

extension UInt64 {
    /// Totals can go down, for example when a GPU queue closes. That counts as no use, not as a huge number.
    func increase(from earlier: UInt64) -> UInt64 { self > earlier ? self - earlier : 0 }
}
