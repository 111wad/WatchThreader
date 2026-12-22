import Foundation
import IOKit

/// Reads the temperature sensors of the chip and the battery from the SMC, the Mac's hardware controller.
///
/// Apple does not document the sensors. Names starting with "Tp" and "Te" follow the load of the performance and
/// efficiency cores, and "Tg" that of the GPU. "TB0T" is the highest of the battery's own sensors.
/// This was checked on an M4. A group that a Mac lacks is left out.
final class TemperatureMeter {
    /// The structure the SMC driver exchanges, with the layout it expects. Only some fields are used here.
    private struct Message {
        enum Command: UInt8 { case read = 5, keyAtIndex = 8, keyInfo = 9 }

        var key: UInt32 = 0
        var version: (UInt8, UInt8, UInt8, UInt8, UInt16) = (0, 0, 0, 0, 0)
        var powerLimits: (UInt16, UInt16, UInt32, UInt32, UInt32) = (0, 0, 0, 0, 0)
        var dataSize: UInt32 = 0
        var dataType: UInt32 = 0
        var dataAttributes: UInt8 = 0
        var padding: (UInt8, UInt8, UInt8) = (0, 0, 0)
        var result: UInt8 = 0
        var status: UInt8 = 0
        var command: UInt8 = 0
        var index: UInt32 = 0
        var bytes: (UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32) = (0, 0, 0, 0, 0, 0, 0, 0)
    }

    private static let floatType = code("flt ")
    /// Sensors that are switched off report values such as 0 or -22.
    private static let plausible: ClosedRange<Float> = 1...130

    private var connection: io_connect_t = 0
    private var cpuSensors: [UInt32] = []
    private var gpuSensors: [UInt32] = []
    private let batterySensors: [UInt32]

    init?() {
        guard MemoryLayout<Message>.size == 80 else { return nil }
        batterySensors = Self.hasBattery() ? [Self.code("TB0T")] : []
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }

        cpuSensors = sensors(prefix: "Te") + sensors(prefix: "Tp")
        gpuSensors = sensors(prefix: "Tg")
    }

    deinit { if connection != 0 { IOServiceClose(connection) } }

    func read() -> Temperatures {
        Temperatures(cpu: average(cpuSensors), gpu: average(gpuSensors), battery: average(batterySensors))
    }

    private static func hasBattery() -> Bool {
        let battery = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard battery != 0 else { return false }
        defer { IOObjectRelease(battery) }
        let installed = IORegistryEntryCreateCFProperty(battery, "BatteryInstalled" as CFString, kCFAllocatorDefault, 0)
        return installed?.takeRetainedValue() as? Bool ?? false
    }

    private func average(_ sensors: [UInt32]) -> Double? {
        let values = sensors.compactMap(temperature).filter(Self.plausible.contains)
        return values.isEmpty ? nil : Double(values.reduce(0, +)) / Double(values.count)
    }

    private func temperature(_ key: UInt32) -> Float? {
        var request = Message()
        request.key = key
        request.dataSize = 4
        return send(.read, request).map { Float(bitPattern: $0.bytes.0) }
    }

    /// The SMC keeps its keys in alphabetical order, so a binary search avoids reading all of them (over 2,000).
    private func sensors(prefix: String) -> [UInt32] {
        let first = Self.code(prefix + "\0\0")
        let last = Self.code(prefix + "~~")
        var low: UInt32 = 0
        var high = keyCount()
        while low < high {
            let middle = (low + high) / 2
            guard let key = key(at: middle) else { return [] }
            if key < first { low = middle + 1 } else { high = middle }
        }
        var found: [UInt32] = []
        while let key = key(at: low), key <= last {
            var request = Message()
            request.key = key
            if let info = send(.keyInfo, request), info.dataType == Self.floatType { found.append(key) }
            low += 1
        }
        return found
    }

    private func keyCount() -> UInt32 {
        var request = Message()
        request.key = Self.code("#KEY")
        request.dataSize = 4
        return send(.read, request).map { UInt32(bigEndian: $0.bytes.0) } ?? 0
    }

    private func key(at index: UInt32) -> UInt32? {
        var request = Message()
        request.index = index
        return send(.keyAtIndex, request)?.key
    }

    private func send(_ command: Message.Command, _ message: Message) -> Message? {
        var request = message
        request.command = command.rawValue
        var answer = Message()
        var size = MemoryLayout<Message>.stride
        let handleMessage: UInt32 = 2
        let result = IOConnectCallStructMethod(
            connection, handleMessage, &request, MemoryLayout<Message>.stride, &answer, &size)
        return result == KERN_SUCCESS && answer.result == 0 ? answer : nil
    }

    private static func code(_ text: String) -> UInt32 { text.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
}
