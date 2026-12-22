import Foundation

/// The app is in English, so figures use English formatting whatever the Mac's region is.
enum Format {
    private static let locale = Locale(identifier: "en_US")

    private static func number(_ value: Double, decimals: Int) -> String {
        value.formatted(.number.precision(.fractionLength(decimals)).locale(locale))
    }

    /// Short label for a chart axis, such as "5 W" or "0.25 W".
    static func axis(_ value: Double, unit: String) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)).locale(locale)) + unit
    }

    static func interval(_ seconds: Double) -> String { axis(seconds, unit: " s") }

    static func watts(_ value: Double) -> String { number(value, decimals: value < 10 ? 2 : 1) + " W" }

    /// Small values keep more detail, because a light app uses well under 1% of a Mac.
    static func percent(_ value: Double) -> String {
        number(value, decimals: value < 1 ? 2 : value < 100 ? 1 : 0) + "%"
    }

    static func temperature(_ celsius: Double) -> String { number(celsius, decimals: 0) + " °C" }

    /// 1 MB is 1,000,000 bytes here, as is usual for network traffic.
    static func data(_ bytes: Double) -> String {
        switch bytes {
        case ..<1000: number(bytes, decimals: 0) + " B"
        case ..<1_000_000: number(bytes / 1000, decimals: 1) + " KB"
        case ..<1_000_000_000: number(bytes / 1_000_000, decimals: 1) + " MB"
        default: number(bytes / 1_000_000_000, decimals: 2) + " GB"
        }
    }

    static func rate(_ bytesPerSecond: Double) -> String { data(bytesPerSecond) + "/s" }

    /// 1 GB is 1024 MB here, as in Activity Monitor.
    static func memory(_ bytes: Double) -> String {
        let megabytes = bytes / 1_048_576
        return megabytes < 1024
            ? number(megabytes, decimals: megabytes < 100 ? 1 : 0) + " MB"
            : number(megabytes / 1024, decimals: 2) + " GB"
    }

    static func energy(wattHours: Double) -> String {
        wattHours < 1
            ? number(wattHours * 1000, decimals: wattHours < 0.1 ? 1 : 0) + " mWh"
            : number(wattHours, decimals: 2) + " Wh"
    }

    static func duration(_ seconds: Double) -> String {
        let pattern: Duration.TimeFormatStyle.Pattern = seconds < 3600 ? .minuteSecond : .hourMinuteSecond
        return Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: pattern).locale(locale))
    }

    static func date(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day().hour().minute().locale(locale))
    }
}
