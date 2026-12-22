import Foundation
import Testing
@testable import WatchThreaderCore

/// A Mac whose counters the test moves by hand.
private final class FakeSystem: SystemReading {
    var time: UInt64 = 1_000_000_000_000
    var identities: [pid_t: ProcessIdentity] = [:]
    var processTotals: [pid_t: ResourceTotals] = [:]
    var coalitionTotals: [UInt64: ResourceTotals] = [:]
    var clients: [GPUClient] = []
    var gpuJoules: Double? = 0
    var network: [NetworkUse]? = []
    var chip = Temperatures()
    /// What the sampler asked for, by the module it is for.
    var readings: Set<Module> = []

    func now() -> UInt64 { time }
    func processIDs() -> [pid_t] { identities.keys.sorted() }
    func identity(of pid: pid_t) -> ProcessIdentity { identities[pid]! }
    func totals(ofProcess pid: pid_t) -> ResourceTotals? { processTotals[pid] }
    func totals(ofCoalition id: UInt64) -> ResourceTotals? { coalitionTotals[id] }
    func gpuClients() -> [GPUClient] {
        readings.insert(.gpu)
        return clients
    }
    func gpuEnergyJoules() -> Double? {
        readings.insert(.power)
        return gpuJoules
    }
    func networkUse() -> [NetworkUse]? {
        readings.insert(.network)
        return network
    }
    func temperatures() -> Temperatures {
        readings.insert(.temperature)
        return chip
    }

    /// Process IDs double as unique IDs, so a higher number means a later process.
    func add(_ pid: pid_t, _ path: String, coalition: UInt64, responsible: pid_t? = nil) {
        identities[pid] = ProcessIdentity(
            path: path, responsiblePID: responsible ?? pid, coalition: coalition, uniqueID: UInt64(pid))
        processTotals[pid] = ResourceTotals()
        if coalitionTotals[coalition] == nil { coalitionTotals[coalition] = ResourceTotals() }
    }

    func end(_ pid: pid_t) {
        identities[pid] = nil
        processTotals[pid] = nil
    }

    func advance(seconds: Double) { time += UInt64(seconds * 1e9) }
}

private let appPath = "/Applications/Demo.app"
private let mainPath = "\(appPath)/Contents/MacOS/Demo"
private let second: UInt64 = 1_000_000_000

@Suite struct SamplerTests {
    private let system = FakeSystem()

    private func makeSampler(coreCount: Int = 1, modules: Set<Module> = .all) -> Sampler<FakeSystem> {
        Sampler(system: system, bundlePath: appPath, coreCount: coreCount, modules: modules)
    }

    @Test func firstReadingIsOnlyAStartingPoint() throws {
        system.add(10, mainPath, coalition: 5)
        system.coalitionTotals[5]!.cpuNanoseconds = 90 * second
        var sampler = makeSampler()
        #expect(sampler.read().sample == nil)
        system.advance(seconds: 1)
        #expect(try #require(sampler.read().sample).cpuPercent == 0)
    }

    @Test func ratesUseTheRealIntervalAndTheWholeMac() throws {
        system.add(10, mainPath, coalition: 5)
        system.coalitionTotals[5]!.footprintBytes = 500
        var sampler = makeSampler(coreCount: 10)
        _ = sampler.read()

        system.advance(seconds: 2)
        system.coalitionTotals[5]!.cpuNanoseconds += 3 * second
        system.coalitionTotals[5]!.energyNanojoules += 8_000_000_000
        let sample = try #require(sampler.read().sample)
        #expect(sample.interval == 2)
        #expect(sample.cpuPercent == 15)
        #expect(sample.cpuWatts == 4)
        #expect(sample.memoryBytes == 500)
    }

    @Test func helpersCountAndOtherAppsDoNot() throws {
        system.add(10, mainPath, coalition: 5)
        system.add(11, "\(appPath)/Contents/Frameworks/Helper.app/Contents/MacOS/Helper", coalition: 5)
        system.add(12, "/System/Library/WebContent", coalition: 6, responsible: 10)
        system.add(13, "/usr/bin/tool", coalition: 5, responsible: 13)
        system.add(14, "/Applications/Demo.app.backup/Contents/MacOS/Demo", coalition: 7)
        system.add(15, "/usr/bin/yes", coalition: 8)
        for (coalition, bytes) in [5: 100, 6: 20, 7: 1_000, 8: 1_000] as [UInt64: UInt64] {
            system.coalitionTotals[coalition]!.footprintBytes = bytes
        }
        var sampler = makeSampler()
        _ = sampler.read()
        system.advance(seconds: 1)
        let sample = try #require(sampler.read().sample)
        #expect(sample.memoryBytes == 120)
        #expect(sample.processCount == 4)
    }

    /// An app started from a terminal shares its coalition with it, so the coalition's totals cannot be used.
    @Test func appInsideAnotherAppsCoalitionIsReadByProcess() throws {
        system.add(3, "/Applications/Terminal.app/Contents/MacOS/Terminal", coalition: 5)
        system.add(10, mainPath, coalition: 5, responsible: 3)
        var sampler = makeSampler()
        _ = sampler.read()
        system.advance(seconds: 1)
        system.coalitionTotals[5]!.cpuNanoseconds += second
        system.processTotals[10]!.cpuNanoseconds += second / 4
        let sample = try #require(sampler.read().sample)
        #expect(sample.cpuPercent == 25)
        #expect(sample.processCount == 1)
    }

    @Test func appOpenedDuringTheRecordingCountsFromItsLaunch() throws {
        system.add(3, "/usr/bin/other", coalition: 2)
        var sampler = makeSampler()
        _ = sampler.read()
        system.advance(seconds: 1)
        #expect(sampler.read().sample == nil)

        system.add(10, mainPath, coalition: 5)
        system.coalitionTotals[5]!.cpuNanoseconds = second / 2
        system.advance(seconds: 1)
        let sample = try #require(sampler.read().sample)
        #expect(sample.cpuPercent == 50)
        #expect(sample.time == 2)
    }

    /// While an app starts, its process still shows the path of the system program that launches it.
    @Test func identityIsReadAgainAfterTheProcessTurnsIntoTheApp() throws {
        system.add(3, "/usr/bin/other", coalition: 2)
        var sampler = makeSampler()
        _ = sampler.read()
        system.add(10, "/usr/libexec/xpcproxy", coalition: 5)
        system.advance(seconds: 1)
        #expect(sampler.read().sample == nil)
        system.identities[10]!.path = mainPath
        system.coalitionTotals[5]!.cpuNanoseconds = second / 2
        system.advance(seconds: 1)
        #expect(try #require(sampler.read().sample).cpuPercent == 50)
    }

    @Test func oldHelperThatJoinsLateDoesNotBringItsHistory() throws {
        system.add(10, mainPath, coalition: 5)
        system.add(12, "/System/Library/Service", coalition: 4)
        system.coalitionTotals[4]!.cpuNanoseconds = 60 * second
        var sampler = makeSampler()
        _ = sampler.read()
        system.end(12)
        system.advance(seconds: 1)
        _ = sampler.read()
        system.add(12, "/System/Library/Service", coalition: 4, responsible: 10)
        system.advance(seconds: 1)
        #expect(try #require(sampler.read().sample).cpuPercent == 0)
    }

    @Test func helperThatEndsIsReadOnceMore() throws {
        system.add(10, mainPath, coalition: 5)
        system.add(12, "/System/Library/WebContent", coalition: 6, responsible: 10)
        var sampler = makeSampler()
        _ = sampler.read()
        system.advance(seconds: 1)
        system.coalitionTotals[6]!.cpuNanoseconds += second / 2
        system.end(12)
        #expect(try #require(sampler.read().sample).cpuPercent == 50)
        system.advance(seconds: 1)
        #expect(try #require(sampler.read().sample).cpuPercent == 0)
    }

    @Test func sameUseIsNotCountedTwiceWhenTheOldestProcessEnds() throws {
        system.add(3, "/usr/bin/other", coalition: 2)
        var sampler = makeSampler()
        _ = sampler.read()
        system.add(10, mainPath, coalition: 5)
        system.add(11, "\(appPath)/Contents/MacOS/Helper", coalition: 5)
        system.coalitionTotals[5]!.cpuNanoseconds = second
        system.processTotals[11]!.cpuNanoseconds = second
        system.advance(seconds: 1)
        _ = sampler.read()
        system.end(10)
        system.advance(seconds: 1)
        #expect(try #require(sampler.read().sample).cpuPercent == 0)
    }

    @Test func gpuPowerIsSplitByShareOfGPUTime() throws {
        system.add(10, mainPath, coalition: 5)
        system.clients = [
            GPUClient(id: 1, pid: 10, gpuNanoseconds: 7_000), GPUClient(id: 2, pid: 99, gpuNanoseconds: 5_000),
        ]
        var sampler = makeSampler()
        _ = sampler.read()
        system.advance(seconds: 1)
        system.clients[0].gpuNanoseconds += 300_000_000
        system.clients[1].gpuNanoseconds += 100_000_000
        system.gpuJoules = 8
        let sample = try #require(sampler.read().sample)
        #expect(abs(try #require(sample.gpuPercent) - 30) < 1e-9)
        #expect(abs(try #require(sample.gpuWatts) - 6) < 1e-9)
    }

    @Test func closedGPUQueueDoesNotProduceASpike() throws {
        system.add(10, mainPath, coalition: 5)
        system.clients = [GPUClient(id: 1, pid: 10, gpuNanoseconds: 9_000_000)]
        var sampler = makeSampler()
        _ = sampler.read()
        system.advance(seconds: 1)
        system.clients[0].gpuNanoseconds = 1_000
        #expect(try #require(sampler.read().sample).gpuPercent == 0)
    }

    @Test func networkIncludesProcessesThatAlreadyEnded() throws {
        system.add(10, mainPath, coalition: 5)
        system.add(20, "/usr/bin/other", coalition: 9)
        var sampler = makeSampler()
        _ = sampler.read()
        system.advance(seconds: 1)
        system.network = [
            NetworkUse(pid: 10, coalition: 5, receivedBytes: 100, sentBytes: 1),
            NetworkUse(pid: 77, coalition: 5, receivedBytes: 20, sentBytes: 2),
            NetworkUse(pid: 20, coalition: 9, receivedBytes: 5_000, sentBytes: 5_000),
        ]
        let sample = try #require(sampler.read().sample)
        #expect(sample.networkReceivedBytes == 120)
        #expect(sample.networkSentBytes == 3)
    }

    @Test func whatTheMacDoesNotReportIsMissingAndNotZero() throws {
        system.gpuJoules = nil
        system.network = nil
        system.add(10, mainPath, coalition: 5)
        var sampler = makeSampler()
        _ = sampler.read()
        system.advance(seconds: 1)
        let sample = try #require(sampler.read().sample)
        #expect(sample.gpuWatts == nil)
        #expect(sample.networkReceivedBytes == nil)
        #expect(sample.cpuTemperature == nil)
        #expect(sample.batteryTemperature == nil)
    }

    @Test(arguments: Module.allCases)
    func onlyTheModuleThatIsOnIsMeasured(module: Module) throws {
        system.add(10, mainPath, coalition: 5)
        system.chip = Temperatures(cpu: 50, gpu: 40, battery: 30)
        var sampler = makeSampler(modules: [module])
        _ = sampler.read()
        system.advance(seconds: 1)
        let sample = try #require(sampler.read().sample)
        #expect((sample.watts != nil) == (module == .power))
        #expect((sample.gpuWatts != nil) == (module == .power))
        #expect((sample.memoryBytes != nil) == (module == .memory))
        #expect((sample.cpuPercent != nil) == (module == .cpu))
        #expect((sample.gpuPercent != nil) == (module == .gpu))
        #expect((sample.networkReceivedBytes != nil) == (module == .network))
        #expect((sample.cpuTemperature != nil) == (module == .temperature))

        let expected: Set<Module> =
            switch module {
            case .power: [.power, .gpu]
            case .cpu, .memory: []
            default: [module]
            }
        #expect(system.readings == expected)
    }
}
