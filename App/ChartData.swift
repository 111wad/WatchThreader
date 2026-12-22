import WatchThreaderCore

/// Recorded samples made ready to draw.
struct ChartData: Sendable {
    struct Point: Identifiable, Sendable {
        let id: Int
        /// Changes after every stretch in which the app was closed, so that no line is drawn across it.
        let segment: Int
        let time: Double
        let cpuWatts: Double?
        let gpuWatts: Double?
        let cpuPercent: Double?
        let gpuPercent: Double?
        let memoryBytes: Double?
        let receivedBytesPerSecond: Double?
        let sentBytesPerSecond: Double?
        let cpuTemperature: Double?
        let gpuTemperature: Double?
        let batteryTemperature: Double?
    }

    let points: [Point]
    /// Samples averaged into each point. 1 when every sample is drawn.
    let samplesPerPoint: Int

    init(samples: [Sample], maximumPoints: Int = 400) {
        let size = max(1, (samples.count + maximumPoints - 1) / maximumPoints)
        samplesPerPoint = size

        var points: [Point] = []
        var bucket: [Sample] = []
        var segment = 0
        func closeBucket() {
            guard let last = bucket.last else { return }
            let duration = bucket.reduce(0) { $0 + $1.interval }
            func average(_ value: (Sample) -> Double) -> Double {
                bucket.reduce(0) { $0 + value($1) * $1.interval } / duration
            }
            func averageIfKnown(_ value: (Sample) -> Double?) -> Double? {
                bucket.allSatisfy { value($0) != nil } ? average { value($0) ?? 0 } : nil
            }
            points.append(Point(
                id: points.count, segment: segment, time: last.time,
                cpuWatts: averageIfKnown(\.cpuWatts), gpuWatts: averageIfKnown(\.gpuWatts),
                cpuPercent: averageIfKnown(\.cpuPercent), gpuPercent: averageIfKnown(\.gpuPercent),
                memoryBytes: averageIfKnown { $0.memoryBytes.map { Double($0) } },
                receivedBytesPerSecond: averageIfKnown(\.receivedBytesPerSecond),
                sentBytesPerSecond: averageIfKnown(\.sentBytesPerSecond),
                cpuTemperature: averageIfKnown(\.cpuTemperature),
                gpuTemperature: averageIfKnown(\.gpuTemperature),
                batteryTemperature: averageIfKnown(\.batteryTemperature)))
            bucket.removeAll(keepingCapacity: true)
        }

        var previousTime: Double?
        for sample in samples {
            if let previousTime, sample.time - sample.interval > previousTime + 0.01 {
                closeBucket()
                segment += 1
            }
            bucket.append(sample)
            if bucket.count == size { closeBucket() }
            previousTime = sample.time
        }
        closeBucket()
        self.points = points
    }

    func point(nearest time: Double) -> Point? { points.min { abs($0.time - time) < abs($1.time - time) } }
}
