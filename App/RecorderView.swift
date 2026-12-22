import SwiftUI
import WatchThreaderCore

/// The small main window: choose an app, start, watch the figures, stop.
struct RecorderView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var isPickingApp = false

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 14) {
            if let release = model.updater.release { UpdateBanner(release: release) }
            appButton
            LiveFigures()
            StatusLine()
            recordButton
            HStack {
                Picker("Sample every", selection: $model.interval) {
                    ForEach(AppModel.intervals, id: \.self) { Text(Format.interval($0)).tag($0) }
                }
                .fixedSize()
                .disabled(model.isRecording)
                Spacer()
                Button("History", systemImage: "clock.arrow.circlepath") { openWindow(id: WindowID.history) }
                Button("Settings", systemImage: "gearshape") { openWindow(id: WindowID.settings) }
                    .labelStyle(.iconOnly).help("Settings")
            }
            .controlSize(.small)
        }
        .padding(16)
        .frame(width: 340)
        .background(Theme.background)
        .containerBackground(Theme.background, for: .window)
        .overlay { TitleBar() }
        .foregroundStyle(Theme.text)
        .tint(Theme.cpu)
        .alert("Something went wrong", isPresented: $model.errorMessage.isPresent) {
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var appButton: some View {
        Button { isPickingApp = true } label: {
            HStack(spacing: 10) {
                if let target = model.target {
                    AppIcon(path: target.path, size: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(target.name).font(.headline).lineLimit(1)
                        Text(target.version.map { "Version \($0)" } ?? "Unknown version")
                            .font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
                    }
                } else {
                    Image(systemName: "app.dashed").font(.system(size: 26)).foregroundStyle(Theme.secondaryText)
                        .frame(width: 32, height: 32)
                    Text("Choose an app").font(.headline)
                }
                Spacer()
                Image(systemName: "chevron.up.chevron.down").foregroundStyle(Theme.secondaryText)
            }
            .padding(10)
            .background(Theme.panel, in: .rect(cornerRadius: 10))
            .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .disabled(model.isRecording)
        .popover(isPresented: $isPickingApp, arrowEdge: .bottom) {
            AppPicker { target in
                model.target = target
                isPickingApp = false
            }
        }
    }

    @ViewBuilder private var recordButton: some View {
        if model.isRecording {
            Button("Stop") {
                model.stop()
                openWindow(id: WindowID.history)
            }
            .buttonStyle(ProminentButtonStyle(fill: Theme.stop, label: .white))
        } else {
            Button(model.target == nil || model.targetIsOpen ? "Start Recording" : "Open and Record") { model.start() }
                .buttonStyle(ProminentButtonStyle(fill: Theme.cpu, label: Theme.onCPU))
                .disabled(model.target == nil)
        }
    }
}

/// Stands in for the system's title, which cannot show the version in a lighter font.
private struct TitleBar: View {
    @Environment(\.appearsActive) private var appearsActive

    private static let widthOfWindowButtons = 84.0

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.safeAreaInsets.top
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("WatchThreader").font(.headline)
                Text("v" + Updater.installedVersion).font(.system(size: 11, weight: .light)).foregroundStyle(Theme.secondaryText)
            }
            .opacity(appearsActive ? 0.85 : 0.45)
            .padding(.leading, Self.widthOfWindowButtons)
            .frame(height: height)
            .offset(y: -height)
        }
        .allowsHitTesting(false)
    }
}

/// Offers the new version. Nothing is downloaded until the user presses the button.
private struct UpdateBanner: View {
    @Environment(AppModel.self) private var model
    let release: Release

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Version \(release.version) is available").font(.callout.weight(.semibold))
                if case .failed(let message, _) = model.updater.state {
                    Text(message).font(.caption).foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Link("What's new", destination: release.page).font(.caption)
            }
            Spacer()
            if model.updater.isBusy {
                ProgressView().controlSize(.small)
            } else {
                Button("Update") { Task { await model.updater.install() } }
                    // It restarts WatchThreader, which would end the recording.
                    .disabled(model.isRecording)
                    .help(model.isRecording ? "Stop the recording to update" : "Installs it and opens WatchThreader again")
            }
        }
        .padding(10)
        .background(Theme.panel, in: .rect(cornerRadius: 10))
        .tint(Theme.gpu)
    }
}

private struct StatusLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 6) {
            if model.isRecording {
                Image(systemName: model.status == .measuring ? "record.circle" : "hourglass")
                    .foregroundStyle(model.status == .measuring ? Theme.cpu : Theme.secondaryText)
            }
            Text(text).lineLimit(1)
            Spacer()
            if model.isRecording { Text(Format.duration(model.elapsed)).monospacedDigit() }
        }
        .font(.callout)
        .foregroundStyle(Theme.secondaryText)
    }

    private var text: String {
        switch model.status {
        case .idle: model.target == nil ? "Pick the app you want to measure" : "Ready"
        case .waiting: "Waiting for \(model.target?.name ?? "the app") to open"
        case .measuring:
            model.latest.map { $0.processCount == 1 ? "Recording 1 process" : "Recording \($0.processCount) processes" }
                ?? "Recording"
        }
    }
}

private struct LiveFigures: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let shown = Module.allCases.filter(model.settings.modules.contains)
        Grid(horizontalSpacing: 10, verticalSpacing: 10) {
            ForEach(Array(stride(from: 0, to: shown.count, by: 2)), id: \.self) { index in
                GridRow {
                    if index + 1 < shown.count {
                        tile(shown[index])
                        tile(shown[index + 1])
                    } else {
                        tile(shown[index]).gridCellColumns(2)
                    }
                }
            }
        }
    }

    private func tile(_ module: Module) -> Tile {
        let sample = model.latest
        return switch module {
        case .power:
            Tile(title: "Power", value: sample?.watts.map(Format.watts), detail: sample.flatMap(powerDetail))
        case .memory:
            Tile(
                title: "Memory", value: sample?.memoryBytes.map { Format.memory(Double($0)) },
                detail: sample?.memoryBytes.map {
                    Format.percent(Double($0) / Double(Machine.current.memoryBytes) * 100) + " of this Mac"
                })
        case .cpu:
            Tile(
                title: "CPU", value: sample?.cpuPercent.map(Format.percent),
                detail: "100% = all \(Machine.current.coreCount) cores", color: Theme.cpu)
        case .gpu:
            Tile(
                title: "GPU", value: sample?.gpuPercent.map(Format.percent), detail: "100% = whole GPU",
                color: Theme.gpu)
        case .network:
            Tile(
                title: "Network", value: sample?.receivedBytesPerSecond.map { "↓ " + Format.rate($0) },
                detail: sample?.sentBytesPerSecond.map { "↑ " + Format.rate($0) })
        case .temperature:
            Tile(
                title: "Mac temperature", value: sample.flatMap(temperature),
                // A Mac without a battery shows nothing about it.
                detail: "CPU / GPU" + (sample?.batteryTemperature.map { " · Battery " + Format.temperature($0) } ?? ""))
        }
    }

    private func powerDetail(_ sample: Sample) -> String? {
        guard let cpu = sample.cpuWatts else { return nil }
        guard let gpu = sample.gpuWatts else { return "CPU only" }
        return "CPU \(Format.watts(cpu)) · GPU \(Format.watts(gpu))"
    }

    private func temperature(_ sample: Sample) -> String? {
        if sample.cpuTemperature == nil && sample.gpuTemperature == nil { return nil }
        return [sample.cpuTemperature, sample.gpuTemperature]
            .map { $0.map { "\(Int($0.rounded()))" } ?? "–" }.joined(separator: " / ") + " °C"
    }
}

/// Compares its texts, so a figure that did not change is not drawn again.
private struct Tile: View, Equatable {
    let title: String
    let value: String?
    let detail: String?
    var color: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                if let color { Circle().fill(color).frame(width: 8, height: 8) }
                Text(title).font(.caption).foregroundStyle(Theme.secondaryText)
            }
            Text(value ?? "–").font(.title2.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            Text(detail ?? " ").font(.caption2).foregroundStyle(Theme.secondaryText).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Theme.panel, in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

struct AppIcon: View {
    let path: String
    let size: CGFloat

    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
            .resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

extension Binding where Value == String? {
    /// True while there is a message. Setting it to false clears the message.
    fileprivate var isPresent: Binding<Bool> {
        Binding<Bool>(get: { wrappedValue != nil }, set: { if !$0 { wrappedValue = nil } })
    }
}
