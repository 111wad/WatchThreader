import SwiftUI
import WatchThreaderCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section {
                Picker("Keep WatchThreader in", selection: $settings.home) {
                    Text("Dock").tag(AppSettings.Home.dock)
                    Text("Menu bar").tag(AppSettings.Home.menuBar)
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("It stays there when you close its windows, and a recording goes on.")
                    .font(.caption).foregroundStyle(Theme.secondaryText)
            }
            Section {
                ForEach(Module.allCases, id: \.self) { module in
                    Toggle(isOn: Binding(
                        get: { settings.modules.contains(module) }, set: { settings.set(module, on: $0) })
                    ) {
                        Label {
                            Text(module.name)
                            Text(module.explanation)
                        } icon: {
                            Image(systemName: module.symbol).foregroundStyle(module.color)
                        }
                    }
                    .disabled(model.isRecording || !settings.canTurnOff(module))
                }
            } header: {
                Text("Modules")
            } footer: {
                Text(
                    model.isRecording
                        ? "Stop the recording to change the modules."
                        : "A module that is off is not recorded. Earlier recordings keep their data.")
                    .font(.caption).foregroundStyle(Theme.secondaryText)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 420)
        .background(Theme.background)
        .containerBackground(Theme.background, for: .window)
        .toolbarBackground(Theme.background, for: .windowToolbar)
        .tint(Theme.stop)
    }
}

extension Module {
    var name: String {
        switch self {
        case .power: "Power"
        case .memory: "Memory"
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .network: "Network"
        case .temperature: "Temperature"
        }
    }

    fileprivate var explanation: String {
        switch self {
        case .power: "Watts and energy of the app"
        case .memory: "Megabytes and share of this Mac"
        case .cpu: "Share of all the cores"
        case .gpu: "Share of the whole GPU"
        case .network: "Download and upload"
        case .temperature: "CPU, GPU and battery of the whole Mac"
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .power: "bolt.fill"
        case .memory: "memorychip"
        case .cpu: "cpu"
        case .gpu: "square.stack.3d.up"
        case .network: "arrow.up.arrow.down"
        case .temperature: "thermometer.medium"
        }
    }

    fileprivate var color: Color {
        switch self {
        case .cpu: Theme.cpu
        case .gpu: Theme.gpu
        default: Theme.neutral
        }
    }
}
