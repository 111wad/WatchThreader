import Foundation

/// Averages and peaks of a recording. Built up sample by sample, so a long recording never has to stay in memory.
public struct Summary: Codable, Sendable, Equatable {
    /// Average weighted by the length of each interval, plus the highest sample.
    public struct Metric: Codable, Sendable, Equatable {
        public private(set) var average = 0.0
        public private(set) var peak = 0.0
        /// Seconds in which there was a value. 0 if the metric was off or the Mac does not report it.
        public private(set) var seconds = 0.0

        public var hasData: Bool { seconds > 0 }
        /// For a metric per second, how much it adds up to.
        public var total: Double { average * seconds }

        mutating func add(_ value: Double?, seconds: Double) {
            guard let value else { return }
            peak = hasData ? max(peak, value) : value
            self.seconds += seconds
            average += (value - average) * (seconds / self.seconds)
        }
    }

    /// Seconds in which the app was running and measured.
    public private(set) var measuredTime = 0.0
    public private(set) var sampleCount = 0
    public private(set) var watts = Metric()
    public private(set) var cpuPercent = Metric()
    public private(set) var gpuPercent = Metric()
    public private(set) var memoryBytes = Metric()
    public private(set) var receivedBytesPerSecond = Metric()
    public private(set) var sentBytesPerSecond = Metric()
    public private(set) var cpuTemperature = Metric()
    public private(set) var gpuTemperature = Metric()
    public private(set) var batteryTemperature = Metric()

    public init() {}

    public var energyWattHours: Double { watts.total / 3600 }

    public mutating func add(_ sample: Sample) {
        let seconds = sample.interval
        guard seconds > 0 else { return }
        measuredTime += seconds
        sampleCount += 1
        watts.add(sample.watts, seconds: seconds)
        cpuPercent.add(sample.cpuPercent, seconds: seconds)
        gpuPercent.add(sample.gpuPercent, seconds: seconds)
        memoryBytes.add(sample.memoryBytes.map { Double($0) }, seconds: seconds)
        receivedBytesPerSecond.add(sample.receivedBytesPerSecond, seconds: seconds)
        sentBytesPerSecond.add(sample.sentBytesPerSecond, seconds: seconds)
        cpuTemperature.add(sample.cpuTemperature, seconds: seconds)
        gpuTemperature.add(sample.gpuTemperature, seconds: seconds)
        batteryTemperature.add(sample.batteryTemperature, seconds: seconds)
    }
}
