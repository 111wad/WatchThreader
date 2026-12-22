import SwiftUI

/// Green, purple and black. Green always stands for the CPU and purple for the GPU.
enum Theme {
    static let background = Color(red: 0x0B / 255, green: 0x0A / 255, blue: 0x0F / 255)
    static let panel = Color(red: 0x17 / 255, green: 0x15 / 255, blue: 0x1E / 255)
    static let gridline = Color(red: 0x2C / 255, green: 0x29 / 255, blue: 0x36 / 255)

    /// Checked together on the background for contrast and for color-blind readers.
    static let cpu = Color(red: 0x1F / 255, green: 0xAF / 255, blue: 0x54 / 255)
    static let gpu = Color(red: 0x9B / 255, green: 0x5C / 255, blue: 0xF6 / 255)
    /// For what belongs to neither: memory and network.
    static let neutral = Color(red: 0xB9 / 255, green: 0xB4 / 255, blue: 0xC7 / 255)
    static let darkNeutral = Color(red: 0x74 / 255, green: 0x6D / 255, blue: 0x86 / 255)

    /// Darker than `gpu` so that white text on it stays readable.
    static let stop = Color(red: 0x7C / 255, green: 0x3A / 255, blue: 0xED / 255)

    static let text = Color(red: 0xF4 / 255, green: 0xF2 / 255, blue: 0xF8 / 255)
    static let secondaryText = Color(red: 0xA5 / 255, green: 0xA0 / 255, blue: 0xB3 / 255)
}

struct ProminentButtonStyle: ButtonStyle {
    let fill: Color
    let label: Color
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(isEnabled ? label : Theme.secondaryText)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(isEnabled ? fill : Theme.panel, in: .rect(cornerRadius: 10))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(.rect(cornerRadius: 10))
    }
}
