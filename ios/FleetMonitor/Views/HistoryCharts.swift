import Charts
import SwiftUI

struct EnergyPanel: View {
    var tracks: [HistoryTrack]
    var color: (String) -> Color
    var range: HistoryRange
    var span: ClosedRange<Date>
    var price: Double

    @State private var selected: Date?
    @ScaledMetric(relativeTo: .footnote) private var height = 170.0

    /// Wh for small bars, so the axis has no strings of zeros.
    private var unit: (name: String, size: Double) {
        var sums: [Date: Double] = [:]
        for track in tracks { for point in track.points { sums[point.start, default: 0] += point.value } }
        return (sums.values.max() ?? 0) < 1000 ? ("Wh", 1) : ("kWh", 1000)
    }

    private var picked: HistoryTrack.Point? { selected.flatMap { date in tracks.lazy.compactMap { $0.point(at: date) }.first } }

    var body: some View {
        let unit = unit
        let picked = picked
        Panel(title: "energy", note: picked.map { range.label($0.start) } ?? "per \(range.barName), \(unit.name)", accent: Theme.battery) {
            Chart {
                ForEach(tracks) { track in
                    ForEach(track.points) { point in
                        BarMark(x: .value("Time", point.start, unit: range.barUnit), y: .value("Energy", point.value / unit.size))
                            .foregroundStyle(color(track.id).opacity((picked == nil || picked?.start == point.start ? 1 : 0.35) * (track.isEstimate ? 0.6 : 1)))
                            .accessibilityLabel("\(track.name), \(range.label(point.start))")
                            .accessibilityValue(Units.energy(point.value))
                    }
                }
            }
            .historyAxes(range, span)
            .dateSelection($selected)
            .frame(height: height)
            VStack(spacing: 6) {
                ForEach(tracks) { track in
                    let wh = selected != nil && picked != nil ? track.point(at: picked!.middle)?.value ?? 0 : track.sum
                    KeyRow(color: color(track.id), name: track.name, isEstimate: track.isEstimate,
                           value: "\(Units.energy(wh)) · \(Units.money(wh / 1000 * price))")
                }
            }
        }
    }
}

struct LinePanel: View {
    var title: String
    var accent: Color
    var tracks: [HistoryTrack]
    var color: (String) -> Color
    var range: HistoryRange
    var span: ClosedRange<Date>
    var ceiling: Double?
    var fills = false
    var summary = "average" // what the values below the chart are when no time is picked
    var average: (String) -> Double?
    var format: (Double) -> String

    @State private var selected: Date?
    @ScaledMetric(relativeTo: .footnote) private var height = 150.0

    private var picked: HistoryTrack.Point? { selected.flatMap { date in tracks.lazy.compactMap { $0.point(at: date) }.first } }

    var body: some View {
        let picked = picked
        let top = ceiling ?? max((tracks.flatMap(\.points).map(\.value).max() ?? 0) * 1.1, 1)
        Panel(title: title, note: picked.map { range.label($0.start, fine: true) } ?? summary, accent: accent) {
            Chart {
                ForEach(tracks) { track in
                    ForEach(Array(track.runs.enumerated()), id: \.offset) { index, run in
                        marks(track, run, "\(track.id) \(index)")
                    }
                }
                if let picked {
                    RuleMark(x: .value("Time", picked.middle)).foregroundStyle(Theme.dim.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 1))
                }
            }
            .historyAxes(range, span)
            .chartYScale(domain: 0...top)
            .dateSelection($selected)
            .frame(height: height)
            VStack(spacing: 6) {
                ForEach(tracks) { track in
                    let value = picked.map { track.point(at: $0.middle)?.value } ?? average(track.id)
                    KeyRow(color: color(track.id), name: track.name, isEstimate: false, value: value.map(format) ?? "–")
                }
            }
        }
    }

    @ChartContentBuilder
    private func marks(_ track: HistoryTrack, _ run: [HistoryTrack.Point], _ key: String) -> some ChartContent {
        ForEach(run) { point in
            if run.count == 1 {
                PointMark(x: .value("Time", point.middle), y: .value(track.name, point.value))
                    .foregroundStyle(color(track.id))
                    .symbolSize(20)
            } else {
                if fills {
                    AreaMark(x: .value("Time", point.middle), y: .value(track.name, point.value), series: .value("Run", key))
                        .foregroundStyle(color(track.id).opacity(0.18))
                        .interpolationMethod(.monotone)
                }
                LineMark(x: .value("Time", point.middle), y: .value(track.name, point.value), series: .value("Run", key))
                    .foregroundStyle(color(track.id))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
        }
    }
}

private struct KeyRow: View {
    var color: Color
    var name: String
    var isEstimate: Bool
    var value: String

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(color.opacity(isEstimate ? 0.6 : 1)).frame(width: 10, height: 10).accessibilityHidden(true)
            Text(name).foregroundStyle(Theme.text)
            if isEstimate { Text("est.").foregroundStyle(Theme.caution).accessibilityLabel("estimated") }
            Spacer(minLength: 8)
            Text(value).foregroundStyle(Theme.text)
        }
        .font(.figure)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    /// Drag on the iPhone, hover on the Mac.
    func dateSelection(_ selected: Binding<Date?>) -> some View {
        #if os(macOS)
        chartOverlay { chart in
            GeometryReader { area in
                Rectangle().fill(.clear).contentShape(.rect).onContinuousHover { phase in
                    guard case .active(let point) = phase, let frame = chart.plotFrame, area[frame].contains(point) else {
                        selected.wrappedValue = nil
                        return
                    }
                    selected.wrappedValue = chart.value(atX: point.x - area[frame].minX)
                }
            }
        }
        #else
        chartXSelection(value: selected)
        #endif
    }

    func historyAxes(_ range: HistoryRange, _ span: ClosedRange<Date>) -> some View {
        chartXScale(domain: span)
            .chartXAxis {
                AxisMarks(values: .stride(by: range.axisStep.unit, count: range.axisStep.count)) { mark in
                    AxisGridLine().foregroundStyle(Theme.unlit)
                    if range != .month || span.upperBound.timeIntervalSince(mark.as(Date.self) ?? .distantPast) > 3 * 86400 {
                        AxisValueLabel(format: range.axisFormat, centered: range == .week).foregroundStyle(Theme.dim)
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine().foregroundStyle(Theme.unlit)
                    AxisValueLabel().foregroundStyle(Theme.dim)
                }
            }
    }
}

private extension HistoryRange {
    var axisStep: (unit: Calendar.Component, count: Int) {
        switch self {
        case .day: (.hour, 6)
        case .week: (.day, 1)
        case .month: (.day, 7)
        case .year: (.month, 2)
        }
    }

    var axisFormat: Date.FormatStyle {
        switch self {
        case .day: .dateTime.hour()
        case .week: .dateTime.weekday(.abbreviated)
        case .month: .dateTime.month(.abbreviated).day()
        case .year: .dateTime.month(.abbreviated)
        }
    }

    var barName: String {
        switch self {
        case .day: "hour"
        case .week, .month: "day"
        case .year: "month"
        }
    }

    /// Names a bar, or with fine a point of a line, which is shorter than a bar.
    func label(_ date: Date, fine: Bool = false) -> String {
        switch (self, fine) {
        case (.day, false): date.formatted(.dateTime.weekday(.abbreviated).hour())
        case (.day, true): date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        case (.week, true), (.month, true): date.formatted(.dateTime.month(.abbreviated).day().hour())
        case (.week, false), (.month, false), (.year, true): date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        case (.year, false): date.formatted(.dateTime.month(.wide).year())
        }
    }
}
