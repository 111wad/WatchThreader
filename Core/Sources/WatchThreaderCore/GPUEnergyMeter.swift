import Foundation

/// Reads the energy counter of the whole GPU through IOReport, the private library behind `powermetrics`.
/// Unlike `powermetrics` it needs no root. Creating one fails if any piece is missing, and GPU power is then left out.
final class GPUEnergyMeter {
    private typealias CopyChannels =
        @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFDictionary>?
    private typealias CreateSubscription =
        @convention(c) (
            UnsafeMutableRawPointer?, CFMutableDictionary,
            UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, CFTypeRef?
        ) -> Unmanaged<CFTypeRef>?
    private typealias CreateSamples =
        @convention(c) (CFTypeRef, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias IntegerValue = @convention(c) (CFDictionary, Int32) -> Int64
    private typealias ChannelLabel = @convention(c) (CFDictionary) -> Unmanaged<CFString>?

    private static let channelsKey = "IOReportChannels"

    private let createSamples: CreateSamples
    private let integerValue: IntegerValue
    private let subscription: CFTypeRef
    private let channels: CFMutableDictionary
    private let joulesPerUnit: Double

    init?() {
        guard let library = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW) else { return nil }
        func function<T>(_ name: String, as type: T.Type) -> T? {
            dlsym(library, name).map { unsafeBitCast($0, to: type) }
        }
        guard let copyChannels = function("IOReportCopyChannelsInGroup", as: CopyChannels.self),
              let createSubscription = function("IOReportCreateSubscription", as: CreateSubscription.self),
              let createSamples = function("IOReportCreateSamples", as: CreateSamples.self),
              let integerValue = function("IOReportSimpleGetIntegerValue", as: IntegerValue.self),
              let channelName = function("IOReportChannelGetChannelName", as: ChannelLabel.self),
              let unitLabel = function("IOReportChannelGetUnitLabel", as: ChannelLabel.self),
              let group = copyChannels("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue()
        else { return nil }

        // Subscribing to this single channel keeps every later read cheap.
        let all = (group as NSDictionary)[Self.channelsKey] as? [NSDictionary] ?? []
        guard let channel = all.first(where: {
            channelName($0)?.takeUnretainedValue() as String? == "GPU Energy"
        }) else { return nil }

        switch (unitLabel(channel)?.takeUnretainedValue() as String?)?.trimmingCharacters(in: .whitespaces) {
        case "nJ": joulesPerUnit = 1e-9
        case "uJ", "µJ": joulesPerUnit = 1e-6
        case "mJ": joulesPerUnit = 1e-3
        default: return nil
        }

        let wanted = NSMutableDictionary(dictionary: group as NSDictionary)
        wanted[Self.channelsKey] = [channel]
        var subscribed: Unmanaged<CFMutableDictionary>?
        guard let subscription = createSubscription(nil, wanted, &subscribed, 0, nil)?.takeRetainedValue(),
              let channels = subscribed?.takeRetainedValue()
        else { return nil }

        self.createSamples = createSamples
        self.integerValue = integerValue
        self.subscription = subscription
        self.channels = channels
    }

    func joules() -> Double? {
        guard let sample = createSamples(subscription, channels, nil)?.takeRetainedValue(),
              let channel = ((sample as NSDictionary)[Self.channelsKey] as? [NSDictionary])?.first
        else { return nil }
        return Double(integerValue(channel, 0)) * joulesPerUnit
    }
}
