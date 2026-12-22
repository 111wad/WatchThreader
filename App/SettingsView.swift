import SwiftUI
import WatchThreaderCore

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Text("General") }
            ModuleSettings().tabItem { Text("Modules") }
        }
        .padding(.top, 8)
        .frame(width: 490)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(Theme.text)
        .background(Theme.background)
        .containerBackground(Theme.background, for: .window)
        .toolbarBackground(Theme.background, for: .windowToolbar)
        .tint(Theme.stop)
    }
}

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        SettingsForm {
            Section {
                Picker("Keep WatchThreader in", selection: $settings.home) {
                    Text("Dock").tag(AppSettings.Home.dock)
                    Text("Menu bar").tag(AppSettings.Home.menuBar)
                }
            } footer: {
                Footnote("It stays there when you close its windows, and a recording goes on.")
            }
            Section {
                Picker("Appearance", selection: $settings.appearance) {
                    Text("Dark").tag(AppSettings.Appearance.dark)
                    Text("Light").tag(AppSettings.Appearance.light)
                    Text("Automatic").tag(AppSettings.Appearance.automatic)
                }
                LabeledContent("Icon") { IconPicker(selection: $settings.icon) }
            }
            Section {
                Picker("Check for updates", selection: $settings.updates) {
                    Text("Yes").tag(UpdateFrequency.everyLaunch)
                    Text("Weekly").tag(UpdateFrequency.weekly)
                    Text("Monthly").tag(UpdateFrequency.monthly)
                    Text("No").tag(UpdateFrequency.never)
                }
                UpdateRow()
            } footer: {
                Footnote("Yes checks every time WatchThreader opens. Checking only asks GitHub for the latest release.")
            }
        }
    }
}

private struct IconPicker: View {
    @Binding var selection: AppSettings.Icon

    var body: some View {
        HStack(spacing: 6) {
            ForEach(AppSettings.Icon.allCases, id: \.self) { icon in
                Button { selection = icon } label: {
                    Image(nsImage: icon.image ?? NSImage()).resizable().interpolation(.high).frame(width: 56, height: 56)
                        .padding(3)
                        .background {
                            RoundedRectangle(cornerRadius: 12)
                                .strokeBorder(Theme.gpu, lineWidth: 2)
                                .opacity(icon == selection ? 1 : 0)
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(icon.name)
                .accessibilityLabel(icon.name)
                .accessibilityAddTraits(icon == selection ? .isSelected : [])
            }
        }
    }
}

private struct UpdateRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let updater = model.updater
        LabeledContent {
            if updater.isBusy {
                ProgressView().controlSize(.small)
            } else if updater.release != nil {
                Button("Update") { Task { await updater.install() } }.disabled(model.isRecording)
            } else {
                Button("Check Now") { Task { await updater.check() } }
            }
        } label: {
            Text("Version \(Updater.installedVersion)")
            Text(status(updater))
        }
    }

    private func status(_ updater: Updater) -> String {
        switch updater.state {
        case .idle: updater.lastCheck.map { "Last checked " + Format.date($0) } ?? "Not checked yet"
        case .checking: "Checking…"
        case .upToDate: "This is the latest version"
        case .available(let release): "Version \(release.version) is available"
        case .installing(let release): "Installing version \(release.version)…"
        case .failed(let message, _): message
        }
    }
}

private struct ModuleSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let settings = model.settings
        SettingsForm {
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
            } footer: {
                Footnote(
                    model.isRecording
                        ? "Stop the recording to change the modules."
                        : "A module that is off is not recorded. Earlier recordings keep their data.")
            }
        }
    }
}

private struct SettingsForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Form { content }
            .formStyle(.grouped)
            .pickerStyle(.segmented)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct Footnote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View { Text(text).font(.caption).foregroundStyle(Theme.secondaryText) }
}

extension AppSettings.Icon {
    fileprivate var name: String {
        switch self {
        case .camo: "Camo"
        case .digitalCamo: "Digital camo"
        case .arctic: "Arctic"
        case .digitalArctic: "Digital arctic"
        }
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
