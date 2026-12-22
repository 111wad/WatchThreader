import Foundation
import Testing
@testable import WatchThreaderCore

private func sample(time: Double, interval: Double = 1, cpu: Double = 0, watts: Double = 0) -> Sample {
    Sample(
        time: time, interval: interval, cpuPercent: cpu, gpuPercent: 12.5, memoryBytes: 1_048_576,
        cpuWatts: watts, gpuWatts: nil, diskReadBytes: 7, diskWrittenBytes: 8, idleWakeups: 9, processCount: 2)
}

@Suite struct RecordingTests {
    @Test func csvRoundTrip() {
        var original = sample(time: 1.5, cpu: 99.25, watts: 6.5)
        #expect(Sample(csvRow: Substring(original.csvRow)) == original)
        original.gpuWatts = 2.25
        #expect(Sample(csvRow: Substring(original.csvRow)) == original)
        #expect(Sample(csvRow: Substring(Sample.csvHeader)) == nil)
        #expect(Sample(csvRow: "1.5,1.0,99") == nil)
    }

    @Test func averagesAreWeightedByTime() {
        var summary = Summary()
        summary.add(sample(time: 1, interval: 1, cpu: 100, watts: 10))
        summary.add(sample(time: 4, interval: 3, cpu: 20, watts: 2))
        #expect(summary.cpuPercent.average == 40)
        #expect(summary.cpuPercent.peak == 100)
        #expect(abs(summary.energyWattHours - 16.0 / 3600) < 1e-12)
    }

    /// Records a real process that keeps one core busy and checks the figures against what that must cost.
    @Test func recordsARealProcess() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appending(path: "Busy.app/Contents/MacOS/Busy")
        try FileManager.default.createDirectory(
            at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Compiled here because macOS does not let copies of its own tools run.
        let source = root.appending(path: "busy.c")
        try "int main(void) { for (volatile unsigned n = 0;; n++) {} }".write(to: source, atomically: true, encoding: .utf8)
        let compiler = try Process.run(
            URL(filePath: "/usr/bin/cc"), arguments: [source.path, "-o", executable.path])
        compiler.waitUntilExit()
        try #require(compiler.terminationStatus == 0)

        let store = SessionStore(directory: root.appending(path: "Sessions"))
        let target = Target(name: "Busy", bundleID: nil, version: nil, path: root.appending(path: "Busy.app").path)
        let recorder = try Recorder(
            target: target, interval: 0.25, store: store, onTick: { _ in }, onError: { Issue.record($0) })

        Thread.sleep(forTimeInterval: 0.6)  // The app is not open yet, and that must not be an error.
        let process = Process()
        process.executableURL = executable
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        Thread.sleep(forTimeInterval: 2)
        let session = recorder.stop()
        process.terminate()

        #expect(session.summary.sampleCount >= 6)
        #expect(session.summary.cpuPercent.peak > 60 && session.summary.cpuPercent.peak < 130)
        #expect(session.summary.memoryBytes.peak > 0)
        #expect(session.summary.watts.peak > 0.1)
        #expect(store.samples(of: session.id).count == session.summary.sampleCount)
        #expect(store.sessions().map(\.id) == [session.id])
        try store.delete(session.id)
        #expect(store.sessions().isEmpty)
    }
}
