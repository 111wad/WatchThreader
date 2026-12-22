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
            let (store, id) = (store, session.id)
            data = await Task.detached { ChartData(samples: store.samples(of: id)) }.value
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            AppIcon(path: session.target.path, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text([session.target.name, session.target.version].compactMap(\.self).joined(separator: " "))
                    .font(.title2.weight(.semibold))
                Text("\(Format.date(session.startedAt)) · \(session.machine.chip) · macOS \(session.machine.systemVersion)")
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
        return Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 6) {
            GridRow {
                Text("")
                ForEach(["Power", "CPU", "GPU", "Memory"], id: \.self) { Text($0) }
                Text("Energy used")
                Text("Measured for")
            }
            .font(.caption).foregroundStyle(Theme.secondaryText)
            GridRow {
                Text("Average").font(.caption).foregroundStyle(Theme.secondaryText)
                Text(Format.watts(figures.watts.average))
                Text(Format.percent(figures.cpuPercent.average))
                Text(Format.percent(figures.gpuPercent.average))
                Text(Format.memory(figures.memoryBytes.average))
                Text(Format.energy(wattHours: figures.energyWattHours))
                Text(Format.duration(figures.measuredTime))
            }
            .font(.title3.weight(.semibold))
            GridRow {
                Text("Peak").font(.caption).foregroundStyle(Theme.secondaryText)
                Text(Format.watts(figures.watts.peak))
                Text(Format.percent(figures.cpuPercent.peak))
                Text(Format.percent(figures.gpuPercent.peak))
                Text(Format.memory(figures.memoryBytes.peak))
            }
            .font(.title3)
        }
        .monospacedDigit()
        .lineLimit(1)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: .rect(cornerRadius: 10))
    }

    @ViewBuilder private func charts(_ data: ChartData) -> some View {
        let hovered = hoveredTime.flatMap(data.point)
        let memory = Double(session.machine.memoryBytes)
        let usesGigabytes = session.summary.memoryBytes.peak >= 1_073_741_824

        MetricChart(
            title: "Power", data: data, hovered: hovered, hoveredTime: $hoveredTime,
            series: [
                .init(name: "CPU", color: Theme.cpu, value: \.cpuWatts),
                .init(name: "GPU", color: Theme.gpu, value: \.gpuWatts),
            ],
            axisUnit: " W", format: Format.watts)
        MetricChart(
            title: "CPU", data: data, hovered: hovered, hoveredTime: $hoveredTime,
            series: [.init(name: "CPU", color: Theme.cpu, value: \.cpuPercent)],
            axisUnit: "%", format: Format.percent)
        MetricChart(
            title: "GPU", data: data, hovered: hovered, hoveredTime: $hoveredTime,
            series: [.init(name: "GPU", color: Theme.gpu, value: \.gpuPercent)],
            axisUnit: "%", format: Format.percent)
        MetricChart(
            title: "Memory", data: data, hovered: hovered, hoveredTime: $hoveredTime,
            series: [.init(name: "Memory", color: Theme.memory, value: \.memoryBytes)],
            axisUnit: usesGigabytes ? " GB" : " MB", axisScale: usesGigabytes ? 1_073_741_824 : 1_048_576,
            format: { Format.memory($0) + " · " + Format.percent($0 / memory * 100) + " of this Mac" })

        if data.samplesPerPoint > 1 {
            Text("Each point is the average of \(data.samplesPerPoint) samples. The peaks above come from every sample.")
                .font(.caption).foregroundStyle(Theme.secondaryText)
        }
    }
}

/// One metric over time. With several series they are stacked, so the top edge is the total.
private struct MetricChart: View {
    struct Series: Identifiable {
        let name: String
        let color: Color
        let value: (ChartData.Point) -> Double
        var id: String { name }
    }

    let title: String
    let data: ChartData
    let hovered: ChartData.Point?
    @Binding var hoveredTime: Double?
    let series: [Series]
    let axisUnit: String
    /// Values are divided by this to be drawn, so that the axis gets round numbers in its own unit.
    var axisScale = 1.0
    let format: (Double) -> String

    private func total(_ point: ChartData.Point) -> Double { series.reduce(0) { $0 + $1.value(point) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Text(title).font(.headline)
                if series.count > 1 {
                    ForEach(series) { item in
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 2).fill(item.color).frame(width: 10, height: 10)
                            Text(item.name + (hovered.map { " " + format(item.value($0)) } ?? ""))
                        }
                        .font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                }
                Spacer()
                if let hovered {
                    Text("\(format(total(hovered))) at \(Format.duration(hovered.time))").font(.callout)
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
                    let base = series[..<index].reduce(0) { $0 + $1.value(point) } / axisScale
                    let top = base + item.value(point) / axisScale
                    AreaMark(
                        x: .value("Time", point.time),
                        yStart: .value("From", base), yEnd: .value(item.name, top),
                        series: .value("Series", "\(item.name) \(point.segment)"))
                        .foregroundStyle(item.color.opacity(series.count > 1 ? 0.75 : 0.12))
                    if series.count == 1 {
                        LineMark(
                            x: .value("Time", point.time), y: .value(item.name, top),
                            series: .value("Series", "\(item.name) \(point.segment)"))
                            .foregroundStyle(item.color)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    }
                }
            }
            if let hovered {
                RuleMark(x: .value("Time", hovered.time))
                    .foregroundStyle(Theme.secondaryText).lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartXSelection(value: $hoveredTime)
        .chartXScale(domain: 0...max(data.points.last?.time ?? 1, 1))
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
