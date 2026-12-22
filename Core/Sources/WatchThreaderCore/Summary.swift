import Foundation

/// Averages and peaks of a recording. Built up sample by sample, so a long recording never has to stay in memory.
public struct Summary: Codable, Sendable, Equatable {
    /// Average weighted by the length of each interval, plus the highest sample.
    public struct Metric: Codable, Sendable, Equatable {
        public private(set) var average = 0.0
        public private(set) var peak = 0.0

        mutating func add(_ value: Double, weight: Double, totalWeight: Double) {
            average += (value - average) * (weight / totalWeight)
            peak = max(peak, value)
        }
    }

    /// Seconds in which the app was running and measured.
    public private(set) var measuredTime = 0.0
    public private(set) var sampleCount = 0
    public private(set) var watts = Metric()
    public private(set) var cpuPercent = Metric()
    public private(set) var gpuPercent = Metric()
    public private(set) var memoryBytes = Metric()

    public init() {}

    public var energyWattHours: Double { watts.average * measuredTime / 3600 }

    public mutating func add(_ sample: Sample) {
        guard sample.interval > 0 else { return }
        measuredTime += sample.interval
        sampleCount += 1
        watts.add(sample.watts, weight: sample.interval, totalWeight: measuredTime)
        cpuPercent.add(sample.cpuPercent, weight: sample.interval, totalWeight: measuredTime)
        gpuPercent.add(sample.gpuPercent, weight: sample.interval, totalWeight: measuredTime)
        memoryBytes.add(Double(sample.memoryBytes), weight: sample.interval, totalWeight: measuredTime)
    }
}
