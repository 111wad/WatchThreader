import Foundation
import Testing
@testable import WatchThreaderCore

private func sample(time: Double, interval: Double = 1, cpu: Double = 0, watts: Double = 0) -> Sample {
    Sample(
        time: time, interval: interval, cpuPercent: cpu, gpuPercent: 12.5, memoryBytes: 1_048_576, cpuWatts: watts)
}

@Suite struct RecordingTests {
    @Test func csvRoundTrip() {
        let empty = sample(time: 1.5, cpu: 9.25, watts: 6.5)
        var full = empty
        full.gpuWatts = 2.25
        full.networkReceivedBytes = 10
        full.networkSentBytes = 11
        full.cpuTemperature = 51.5
        full.gpuTemperature = 42.25
        full.batteryTemperature = 32.5
        full.diskReadBytes = 7
        full.diskWrittenBytes = 8
        full.idleWakeups = 9
        full.processCount = 2
        let onlyMemory = Sample(time: 5, interval: 1, memoryBytes: 3)
        let text = [
            SampleTable.header, SampleTable.row(empty), SampleTable.row(full), SampleTable.row(onlyMemory), "3.0,1.0,99",
        ].joined(separator: "\n")
        #expect(SampleTable.samples(in: text, coreCount: 10) == [empty, full, onlyMemory])
    }

    @Test func averagesAreWeightedByTime() {
        var summary = Summary()
        summary.add(sample(time: 1, interval: 1, cpu: 100, watts: 10))
        summary.add(sample(time: 4, interval: 3, cpu: 20, watts: 2))
        #expect(summary.cpuPercent.average == 40)
        #expect(summary.cpuPercent.peak == 100)
        #expect(summary.memoryBytes.average == 1_048_576)
        #expect(abs(summary.energyWattHours - 16.0 / 3600) < 1e-12)
        #expect(!summary.cpuTemperature.hasData)
    }

    /// Files as version 0.1 wrote them, when 100% of CPU meant one core.
    @Test func readsRecordingsOfVersion01() throws {
        let store = SessionStore(directory: .temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let id = UUID()
        try FileManager.default.createDirectory(at: store.folder(of: id), withIntermediateDirectories: true)
        try """
            {"id": "\(id.uuidString)", "interval": 1, "startedAt": "2026-12-22T12:00:00Z", "endedAt": "2026-12-22T12:00:02Z",
             "machine": {"chip": "Apple M4", "coreCount": 10, "memoryBytes": 17179869184, "systemVersion": "27.3.0"},
             "target": {"name": "Demo", "path": "/Applications/Demo.app"},
             "summary": {"cpuPercent": {"average": 50, "peak": 80}, "gpuPercent": {"average": 0, "peak": 0},
                         "memoryBytes": {"average": 5, "peak": 5}, "watts": {"average": 1, "peak": 2},
                         "measuredTime": 2, "sampleCount": 2}}
            """.write(to: store.folder(of: id).appending(path: "session.json"), atomically: true, encoding: .utf8)
        try """
            time_s,interval_s,cpu_percent,gpu_percent,memory_bytes,cpu_watts,gpu_watts,disk_read_bytes,disk_written_bytes,idle_wakeups,processes
            1.0000,1.0000,20.0000,0.0000,5,0.0000,,0,0,3,2
            2.0000,1.0000,80.0000,0.0000,5,2.0000,0.0000,0,0,3,2
            """.write(to: store.samplesFile(of: id), atomically: true, encoding: .utf8)

        let session = try #require(store.sessions().first)
        #expect(session.summary.cpuPercent.peak == 8)
        #expect(session.summary.cpuPercent.average == 5)
        #expect(session.summary.watts.peak == 2)
        #expect(store.samples(of: session).map(\.processCount) == [2, 2])
    }

    /// Records real apps that keep one core busy and checks that the figures say so. In the second one the work
    /// is done by processes that live 50 ms, too short to be seen in a list of processes.
    @Test(arguments: ["for (;;) burn(1);", "for (;;) { pid_t p = fork(); if (!p) { burn(0.05); _exit(0); } waitpid(p, 0, 0); }"])
    func recordsARealApp(work: String) async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appending(path: "Busy.app")
        let executable = app.appending(path: "Contents/MacOS/Busy")
        try FileManager.default.createDirectory(
            at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        let info: NSDictionary = [
            "CFBundleExecutable": "Busy", "CFBundleIdentifier": "test.busy.\(UUID().uuidString)",
            "CFBundlePackageType": "APPL", "LSUIElement": true,
        ]
        try info.write(to: app.appending(path: "Contents/Info.plist"))
        let source = root.appending(path: "busy.c")
        try """
            #include <sys/wait.h>
            #include <time.h>
            #include <unistd.h>
            static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }
            static void burn(double seconds) { for (double end = now() + seconds; now() < end;) {} }
            int main(void) { alarm(20); \(work) }
            """.write(to: source, atomically: true, encoding: .utf8)
        try run("/usr/bin/cc", source.path, "-o", executable.path)

        let store = SessionStore(directory: root.appending(path: "Sessions"))
        let recorder = try Recorder(
            target: Target(name: "Busy", bundleID: nil, version: nil, path: app.path), interval: 0.5, store: store,
            onTick: { _ in }, onError: { Issue.record($0) })
        try await Task.sleep(for: .seconds(0.7))  // The app is not open yet, and that must not be an error.
        try run("/usr/bin/open", "-gn", app.path)
        try await Task.sleep(for: .seconds(4))
        let session = recorder.stop()
        try? run("/usr/bin/pkill", "-f", executable.path)

        let samples = store.samples(of: session)
        #expect(samples.count == session.summary.sampleCount)
        #expect(samples.count >= 5)
        // macOS can hold a program it has never seen for a second or two before letting it run. After that,
        // and after the interval in which it starts, it must show one core, with room for a busy Mac.
        let cores = samples.map { ($0.cpuPercent ?? 0) / 100 * Double(session.machine.coreCount) }
            .drop { $0 < 0.05 }.dropFirst()
        try #require(cores.count >= 2)
        let average = cores.reduce(0, +) / Double(cores.count)
        #expect(average > 0.7 && average < 1.1)
        #expect(session.summary.watts.average > 0)
        #expect(session.summary.memoryBytes.peak > 500_000)

        #expect(store.sessions().map(\.id) == [session.id])
        try store.delete(session.id)
        #expect(store.sessions().isEmpty)
    }

    private func run(_ path: String, _ arguments: String...) throws {
        let process = try Process.run(URL(filePath: path), arguments: arguments)
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
    }
}
