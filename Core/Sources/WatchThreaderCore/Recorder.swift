import Foundation

/// Measures one app on a timer and writes what it finds to disk.
///
/// All mutable state is only touched on `queue`, which is what makes the unchecked conformance safe.
public final class Recorder: @unchecked Sendable {
    public typealias Tick = Sampler<LiveSystem>.Tick

    /// Samples are written in groups, so that recording causes almost no disk activity.
    /// A crash loses at most this many seconds.
    private static let secondsPerWrite = 15.0

    private let queue = DispatchQueue(label: "WatchThreader.Recorder", qos: .utility)
    private let store: SessionStore
    private let onTick: @Sendable (Tick) -> Void
    private let onError: @Sendable (any Error) -> Void

    private var session: Session
    private var sampler: Sampler<LiveSystem>
    private let file: FileHandle
    private var pendingRows: [String] = []
    private var timer: (any DispatchSourceTimer)?
    private var reportsTicks = true
    private var lastTick = ContinuousClock.now

    /// Starts recording right away. The app does not have to be running yet.
    public init(
        target: Target, interval: Double, modules: Set<Module> = .all, store: SessionStore = SessionStore(),
        onTick: @escaping @Sendable (Tick) -> Void, onError: @escaping @Sendable (any Error) -> Void
    ) throws {
        self.store = store
        self.onTick = onTick
        self.onError = onError
        session = Session(id: UUID(), target: target, machine: .current, startedAt: .now, interval: interval)
        sampler = Sampler(
            system: LiveSystem(modules: modules), bundlePath: target.resolvedPath,
            coreCount: Machine.current.coreCount, modules: modules)

        try store.save(session)
        let samples = store.samplesFile(of: session.id)
        try Data((SampleTable.header + "\n").utf8).write(to: samples)
        file = try FileHandle(forWritingTo: samples)
        try file.seekToEnd()

        queue.sync {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            // The leeway lets macOS group this wake-up with others. Rates use the measured interval, so it costs no accuracy.
            timer.schedule(
                deadline: .now(), repeating: interval, leeway: .milliseconds(Int(interval * 50)))
            timer.setEventHandler { [weak self] in self?.tick() }
            self.timer = timer
            timer.resume()
        }
    }

    /// Turn off while no window is visible, so that nothing is drawn. Recording continues.
    public func setReportsTicks(_ enabled: Bool) { queue.async { self.reportsTicks = enabled } }

    /// Saves everything and returns the finished recording.
    public func stop() -> Session {
        queue.sync {
            guard let timer else { return session }
            timer.cancel()
            self.timer = nil
            // Counters are too coarse for a very short interval, which could show up as a false peak.
            if lastTick.duration(to: .now) >= .seconds(session.interval / 2) { tick() }
            session.endedAt = .now
            do {
                try writePendingRows()
                try file.close()
                try store.save(session)
            } catch {
                onError(error)
            }
            return session
        }
    }

    private func tick() {
        lastTick = .now
        let tick = autoreleasepool { sampler.read() }
        if let sample = tick.sample {
            session.summary.add(sample)
            pendingRows.append(SampleTable.row(sample))
            if Double(pendingRows.count) * session.interval >= Self.secondsPerWrite {
                do { try writePendingRows() } catch { onError(error) }
            }
        }
        if reportsTicks { onTick(tick) }
    }

    private func writePendingRows() throws {
        guard !pendingRows.isEmpty else { return }
        try file.write(contentsOf: Data((pendingRows.joined(separator: "\n") + "\n").utf8))
        pendingRows.removeAll(keepingCapacity: true)
    }
}
