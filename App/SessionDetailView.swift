import Charts
import SwiftUI
import UniformTypeIdentifiers
import WatchThreaderCore

struct SessionDetailView: View {
    let session: Session
    let store: SessionStore
    let onDelete: () -> Void

    @State private var data: ChartData?
    @State private var hoveredTime: Double?
    @State private var isExporting = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                summary
                if let data {
                    if data.points.isEmpty {
                        Text("\(session.target.name) was not open during this recording, so there is nothing to show.")
                            .foregroundStyle(Theme.secondaryText)
                    } else {
                        charts(data)
                    }
                }
            }
            .padding(20)
        }
        .background(Theme.background)
        .foregroundStyle(Theme.text)
        .toolbar {
            Button("Export CSV", systemImage: "square.and.arrow.up") { isExporting = true }
            Button("Show in Finder", systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([store.samplesFile(of: session.id)])
            }
            Button("Delete", systemImage: "trash", action: onDelete)
        }
        .fileExporter(
            isPresented: $isExporting, item: CSVFile(url: store.samplesFile(of: session.id)),
            contentTypes: [.commaSeparatedText],
            defaultFilename: "\(session.target.name) \(session.startedAt.formatted(.iso8601.year().month().day()))"
        ) { _ in }
        .task {
            let (store, session) = (store, session)
            data = await Task.detached { ChartData(samples: store.samples(of: session)) }.value
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            AppIcon(path: session.target.path, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text([session.target.name, session.target.version].compactMap(\.self).joined(separator: " "))
                    .font(.title2.weight(.semibold))
                Text([
                    Format.date(session.startedAt), "measured for \(Format.duration(session.summary.measuredTime))",
                    session.machine.chip, "macOS \(session.machine.systemVersion)",
                ].joined(separator: " · "))
                    .font(.callout).foregroundStyle(Theme.secondaryText)
                if session.endedAt == nil {
                    Label("WatchThreader closed before this recording was stopped", systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(Theme.secondaryText)
                }
            }
        }
    }

    private var summary: some View {
        let figures = session.summary
        return Grid(alignment: .leading, horizontalSpacing: 36, verticalSpacing: 7) {
            GridRow {
                Text("")
                Text("Average")
                Text("Peak")
                Text("Total")
            }
            .font(.caption).foregroundStyle(Theme.secondaryText)
            row("Power", figures.watts, Format.watts, total: Format.energy(wattHours: figures.energyWattHours))
            row("CPU", figures.cpuPercent, Format.percent)
            row("GPU", figures.gpuPercent, Format.percent)
            row("Memory", figures.memoryBytes, Format.memory)
            row(
                "Download", figures.receivedBytesPerSecond, Format.rate,
                total: Format.data(figures.receivedBytesPerSecond.total))
            row("Upload", figures.sentBytesPerSecond, Format.rate, total: Format.data(figures.sentBytesPerSecond.total))
            row("CPU temperature*", figures.cpuTemperature, Format.temperature)
            row("GPU temperature*", figures.gpuTemperature, Format.temperature)
            row("Battery temperature*", figures.batteryTemperature, Format.temperature)
            if hasTemperatures {
                Text("* Of the whole Mac, so other apps affect it too").font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .monospacedDigit()
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: .rect(cornerRadius: 10))
    }

    private var hasTemperatures: Bool {
        let figures = session.summary
        return [figures.cpuTemperature, figures.gpuTemperature, figures.batteryTemperature].contains(where: \.hasData)
    }

    @ViewBuilder private func row(
        _ name: String, _ metric: Summary.Metric, _ format: (Double) -> String, total: String? = nil
    ) -> some View {
        if metric.hasData {
            GridRow {
                Text(name).foregroundStyle(Theme.secondaryText)
                Text(format(metric.average)).fontWeight(.semibold)
                Text(format(metric.peak))
                Text(total ?? "")
            }
        }
    }

    @ViewBuilder private func charts(_ data: ChartData) -> some View {
        let hovered = hoveredTime.flatMap(data.point)
        let figures = session.summary
        let memory = Double(session.machine.memoryBytes)
        let usesGigabytes = figures.memoryBytes.peak >= 1_073_741_824
        let usesMegabytes = max(figures.receivedBytesPerSecond.peak, figures.sentBytesPerSecond.peak) >= 1_000_000

        if figures.watts.hasData {
            MetricChart(
                title: "Power", style: .stacked, data: data, hovered: hovered, hoveredTime: $hoveredTime,
                series: [
                    .init(name: "CPU", color: Theme.cpu, value: \.cpuWatts),
                    .init(name: "GPU", color: Theme.gpu, value: \.gpuWatts),
                ],
                axisUnit: " W", format: Format.watts)
        }
        if figures.cpuPercent.hasData {
            MetricChart(
                title: "CPU", style: .line, data: data, hovered: hovered, hoveredTime: $hoveredTime,
                series: [.init(name: "CPU", color: Theme.cpu, value: \.cpuPercent)],
                axisUnit: "%", format: Format.percent)
        }
        if figures.gpuPercent.hasData {
            MetricChart(
                title: "GPU", style: .line, data: data, hovered: hovered, hoveredTime: $hoveredTime,
                series: [.init(name: "GPU", color: Theme.gpu, value: \.gpuPercent)],
                axisUnit: "%", format: Format.percent)
        }
        if figures.memoryBytes.hasData {
            MetricChart(
                title: "Memory", style: .line, data: data, hovered: hovered, hoveredTime: $hoveredTime,
                series: [.init(name: "Memory", color: Theme.neutral, value: \.memoryBytes)],
                axisUnit: usesGigabytes ? " GB" : " MB", axisScale: usesGigabytes ? 1_073_741_824 : 1_048_576,
                format: { Format.memory($0) + " · " + Format.percent($0 / memory * 100) + " of this Mac" })
        }
        if figures.receivedBytesPerSecond.hasData {
            MetricChart(
                title: "Network", style: .stacked, data: data, hovered: hovered, hoveredTime: $hoveredTime,
                series: [
                    .init(name: "Download", color: Theme.neutral, value: \.receivedBytesPerSecond),
                    .init(name: "Upload", color: Theme.darkNeutral, value: \.sentBytesPerSecond),
                ],
                axisUnit: usesMegabytes ? " MB/s" : " KB/s", axisScale: usesMegabytes ? 1_000_000 : 1000,
                format: Format.rate)
        }
        if hasTemperatures {
            let temperatures: [(metric: Summary.Metric, series: MetricChart.Series)] = [
                (figures.cpuTemperature, .init(name: "CPU", color: Theme.cpu, value: \.cpuTemperature)),
                (figures.gpuTemperature, .init(name: "GPU", color: Theme.gpu, value: \.gpuTemperature)),
                (figures.batteryTemperature, .init(name: "Battery", color: Theme.neutral, value: \.batteryTemperature)),
            ]
            MetricChart(
                title: "Temperature, whole Mac", style: .separateLines, data: data, hovered: hovered,
                hoveredTime: $hoveredTime, series: temperatures.filter(\.metric.hasData).map(\.series),
                axisUnit: " °C", format: Format.temperature)
        }

        if data.samplesPerPoint > 1 {
            Text("Each point is the average of \(data.samplesPerPoint) samples. The peaks above come from every sample.")
                .font(.caption).foregroundStyle(Theme.secondaryText)
        }
    }
}

/// One metric over time.
private struct MetricChart: View {
    enum Style {
        case line
        /// The series add up, so the top edge is the total.
        case stacked
        /// The series do not add up, and the axis does not start at zero.
        case separateLines
    }

    struct Series: Identifiable {
        let name: String
        let color: Color
        /// Nil where there was no reading.
        let value: (ChartData.Point) -> Double?
        var id: String { name }
    }

    let title: String
    let style: Style
    let data: ChartData
    let hovered: ChartData.Point?
    @Binding var hoveredTime: Double?
    let series: [Series]
    let axisUnit: String
    /// Values are divided by this to be drawn, so that the axis gets round numbers in its own unit.
    var axisScale = 1.0
    let format: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Text(title).font(.headline)
                if series.count > 1 {
                    ForEach(series) { item in
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 2).fill(item.color).frame(width: 10, height: 10)
                            Text(item.name + (hovered.flatMap(item.value).map { " " + format($0) } ?? ""))
                        }
                        .font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                }
                Spacer()
                if let hovered {
                    let total = series.reduce(0) { $0 + ($1.value(hovered) ?? 0) }
                    Text((style == .separateLines ? "" : format(total) + " ") + "at " + Format.duration(hovered.time))
                        .font(.callout)
                }
            }
            .monospacedDigit()
            chart.frame(height: 130)
        }
        .padding(14)
        .background(Theme.panel, in: .rect(cornerRadius: 10))
    }

    private var chart: some View {
        Chart {
            ForEach(Array(series.enumerated()), id: \.element.id) { index, item in
                ForEach(data.points) { point in
                    if let value = item.value(point) {
                        let below = style == .stacked ? series[..<index].reduce(0) { $0 + ($1.value(point) ?? 0) } : 0
                        let segment = "\(item.name) \(point.segment)"
                        if style != .separateLines {
                            AreaMark(
                                x: .value("Time", point.time), yStart: .value("From", below / axisScale),
                                yEnd: .value(item.name, (below + value) / axisScale),
                                series: .value("Series", segment))
                                .foregroundStyle(item.color.opacity(style == .stacked ? 0.75 : 0.12))
                        }
                        if style != .stacked {
                            LineMark(
                                x: .value("Time", point.time), y: .value(item.name, value / axisScale),
                                series: .value("Series", segment))
                                .foregroundStyle(item.color)
                                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        }
                    }
                }
            }
            if style != .separateLines, data.points.allSatisfy({ point in series.allSatisfy { ($0.value(point) ?? 0) == 0 } }) {
                // Without another value there would be no scale, and the zeros would float in the middle.
                RuleMark(y: .value("Scale", 1)).foregroundStyle(.clear)
            }
            if let hovered {
                RuleMark(x: .value("Time", hovered.time))
                    .foregroundStyle(Theme.secondaryText).lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartXSelection(value: $hoveredTime)
        .chartXScale(domain: 0...max(data.points.last?.time ?? 1, 1))
        .chartYScale(domain: .automatic(includesZero: style != .separateLines))
        .chartXAxis {
            AxisMarks { value in
                AxisValueLabel { if let time = value.as(Double.self) { Text(Format.duration(time)) } }
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Theme.gridline)
                AxisValueLabel { if let number = value.as(Double.self) { Text(Format.axis(number, unit: axisUnit)) } }
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .accessibilityLabel("\(title) over time")
    }
}

private struct CSVFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { SentTransferredFile($0.url) }
    }
}
