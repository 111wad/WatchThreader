import Foundation
import Testing
@testable import WatchThreaderCore

/// A Mac whose counters the test moves by hand.
private final class FakeSystem: SystemReading {
    struct FakeProcess {
        var path: String
        var responsible: pid_t
        var usage: ProcessUsage
    }

    var time: UInt64 = 1_000_000_000_000
    var processes: [pid_t: FakeProcess] = [:]
    var clients: [GPUClient] = []
    var gpuJoules: Double? = 0

    func now() -> UInt64 { time }
    func processIDs() -> [pid_t] { Array(processes.keys) }
    func executablePath(of pid: pid_t) -> String? { processes[pid]?.path }
    func responsiblePID(for pid: pid_t) -> pid_t { processes[pid]?.responsible ?? pid }
    func usage(of pid: pid_t) -> ProcessUsage? { processes[pid]?.usage }
    func gpuClients() -> [GPUClient] { clients }
    func gpuEnergyJoules() -> Double? { gpuJoules }

    func add(_ pid: pid_t, _ path: String, responsible: pid_t? = nil, startTime: UInt64 = 0, footprint: UInt64 = 0) {
        processes[pid] = FakeProcess(
            path: path, responsible: responsible ?? pid,
            usage: ProcessUsage(startTime: startTime, footprintBytes: footprint))
    }

    func advance(seconds: Double) { time += UInt64(seconds * 1e9) }
}

private let appPath = "/Applications/Demo.app"

@Suite struct SamplerTests {
    private let system = FakeSystem()

    @Test func firstReadingIsOnlyAStartingPoint() {
        system.add(10, "\(appPath)/Contents/MacOS/Demo")
        system.processes[10]!.usage.cpuNanoseconds = 90_000_000_000
        var sampler = Sampler(system: system, bundlePath: appPath)
        #expect(sampler.read().sample == nil)
    }

    @Test func ratesUseTheRealInterval() throws {
        system.add(10, "\(appPath)/Contents/MacOS/Demo", footprint: 500)
        var sampler = Sampler(system: system, bundlePath: appPath)
        _ = sampler.read()

        system.advance(seconds: 2)
        system.processes[10]!.usage.cpuNanoseconds += 3_000_000_000
        system.processes[10]!.usage.energyNanojoules += 8_000_000_000
        let sample = try #require(sampler.read().sample)
        #expect(sample.interval == 2)
        #expect(sample.cpuPercent == 150)
        #expect(sample.cpuWatts == 4)
        #expect(sample.memoryBytes == 500)
    }

    @Test func helpersCountAndOtherAppsDoNot() throws {
        system.add(10, "\(appPath)/Contents/MacOS/Demo", footprint: 100)
        system.add(11, "\(appPath)/Contents/Frameworks/Helper.app/Contents/MacOS/Helper", footprint: 20)
        system.add(12, "/System/Library/WebContent", responsible: 10, footprint: 3)
        system.add(13, "/Applications/Demo.app.backup/Contents/MacOS/Demo", footprint: 1_000)
        system.add(14, "/usr/bin/yes", footprint: 1_000)
        var sampler = Sampler(system: system, bundlePath: appPath)
        _ = sampler.read()
        system.advance(seconds: 1)
        let sample = try #require(sampler.read().sample)
        #expect(sample.memoryBytes == 123)
        #expect(sample.processCount == 3)
    }

    @Test func appOpenedDuringTheRecordingCountsFromItsLaunch() throws {
        var sampler = Sampler(system: system, bundlePath: appPath)
        _ = sampler.read()
        system.advance(seconds: 1)
        #expect(sampler.read().sample == nil)

        system.add(10, "\(appPath)/Contents/MacOS/Demo", startTime: system.time + 100)
        system.processes[10]!.usage.cpuNanoseconds = 500_000_000
        system.advance(seconds: 1)
        let sample = try #require(sampler.read().sample)
        #expect(sample.cpuPercent == 50)
        #expect(sample.time == 2)
    }

    @Test func oldProcessThatJoinsLateDoesNotBringItsHistory() throws {
        system.add(10, "\(appPath)/Contents/MacOS/Demo")
        var sampler = Sampler(system: system, bundlePath: appPath)
        _ = sampler.read()
        system.add(12, "/System/Library/Service", responsible: 10, startTime: 5)
        system.processes[12]!.usage.cpuNanoseconds = 60_000_000_000
        system.advance(seconds: 1)
        #expect(try #require(sampler.read().sample).cpuPercent == 0)
    }

    @Test func reusedProcessIDStartsAgain() throws {
        system.add(10, "\(appPath)/Contents/MacOS/Demo", startTime: 5)
        system.processes[10]!.usage.cpuNanoseconds = 9_000_000_000
        var sampler = Sampler(system: system, bundlePath: appPath)
        _ = sampler.read()
        system.add(10, "\(appPath)/Contents/MacOS/Demo", startTime: system.time + 1)
        system.processes[10]!.usage.cpuNanoseconds = 250_000_000
        system.advance(seconds: 1)
        #expect(try #require(sampler.read().sample).cpuPercent == 25)
    }

    @Test func gpuPowerIsSplitByShareOfGPUTime() throws {
        system.add(10, "\(appPath)/Contents/MacOS/Demo")
        system.clients = [
            GPUClient(id: 1, pid: 10, gpuNanoseconds: 7_000), GPUClient(id: 2, pid: 99, gpuNanoseconds: 5_000),
        ]
        var sampler = Sampler(system: system, bundlePath: appPath)
        _ = sampler.read()
        system.advance(seconds: 1)
        system.clients[0].gpuNanoseconds += 300_000_000
        system.clients[1].gpuNanoseconds += 100_000_000
        system.gpuJoules = 8
        let sample = try #require(sampler.read().sample)
        #expect(abs(sample.gpuPercent - 30) < 1e-9)
        #expect(abs(try #require(sample.gpuWatts) - 6) < 1e-9)
    }

    @Test func missingGPUEnergyIsNotReportedAsZero() throws {
        system.gpuJoules = nil
        system.add(10, "\(appPath)/Contents/MacOS/Demo")
        var sampler = Sampler(system: system, bundlePath: appPath)
        _ = sampler.read()
        system.advance(seconds: 1)
        #expect(try #require(sampler.read().sample).gpuWatts == nil)
    }

    @Test func closedGPUQueueDoesNotProduceASpike() throws {
        system.add(10, "\(appPath)/Contents/MacOS/Demo")
        system.clients = [GPUClient(id: 1, pid: 10, gpuNanoseconds: 9_000_000)]
        var sampler = Sampler(system: system, bundlePath: appPath)
        _ = sampler.read()
        system.advance(seconds: 1)
        system.clients[0].gpuNanoseconds = 1_000
        #expect(try #require(sampler.read().sample).gpuPercent == 0)
    }
}
