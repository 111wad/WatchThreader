import SwiftUI

/// Green, purple and black. Green always stands for the CPU and purple for the GPU.
///
/// In each mode the chart colors were checked together for contrast and for color-blind readers.
enum Theme {
    static let background = color(dark: 0x0B0A0F, light: 0xF5F4F9)
    static let panel = color(dark: 0x17151E, light: 0xFFFFFF)
    static let gridline = color(dark: 0x2C2936, light: 0xE4E1EC)

    static let cpu = color(dark: 0x1FAF54, light: 0x16803D)
    static let gpu = color(dark: 0x9B5CF6, light: 0x7C3AED)
    /// For what belongs to neither: memory and network.
    static let neutral = color(dark: 0xB9B4C7, light: 0x564F68)
    static let darkNeutral = color(dark: 0x746D86, light: 0x8E86A0)

    /// For text on `cpu`.
    static let onCPU = color(dark: 0x000000, light: 0xFFFFFF)
    /// Dark enough for white text in both modes.
    static let stop = color(dark: 0x7C3AED, light: 0x7C3AED)

    static let text = color(dark: 0xF4F2F8, light: 0x17141F)
    static let secondaryText = color(dark: 0xA5A0B3, light: 0x625B73)

    private static func color(dark: Int, light: Int) -> Color {
        func color(_ hex: Int) -> NSColor {
            func part(_ shift: Int) -> CGFloat { CGFloat(hex >> shift & 0xFF) / 255 }
            return NSColor(srgbRed: part(16), green: part(8), blue: part(0), alpha: 1)
        }
        let (dark, light) = (color(dark), color(light))
        return Color(nsColor: NSColor(name: nil) {
            $0.bestMatch(from: [.darkAqua, .aqua]) == .aqua ? light : dark
        })
    }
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
