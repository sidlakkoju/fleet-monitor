import Charts
import SwiftUI

struct EnergyPanel: View {
    var tracks: [HistoryTrack]
    var color: (String) -> Color
    var range: HistoryRange
    var span: ClosedRange<Date>
    var price: Double

    @AppStorage("energyShowsShares") private var showsShares = false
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
            .historyAxes(span)
            .dateSelection($selected)
            .frame(height: height)
            let amounts = tracks.map { track in picked.map { track.point(at: $0.middle)?.value ?? 0 } ?? track.sum }
            KeyRows(tracks: tracks, amounts: amounts, color: color, showsShares: $showsShares) {
                "\(Units.energy($0)) · \(Units.money($0 / 1000 * price))"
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
    var average: (String) -> Double?
    var format: (Double) -> String

    @AppStorage("powerShowsShares") private var showsShares = false
    @State private var selected: Date?

    var body: some View {
        let picked = selected.flatMap { LineChart.pick(tracks, $0) }
        Panel(title: title, note: picked.map { range.label($0.start, fine: true) } ?? "average", accent: accent) {
            LineChart(tracks: tracks, color: color, range: range, span: span, ceiling: ceiling, fills: fills, average: average, format: format,
                      showsShares: $showsShares, selected: $selected)
        }
    }
}

struct LineChart: View {
    var tracks: [HistoryTrack]
    var color: (String) -> Color
    var isDashed: (String) -> Bool = { _ in false }
    var range: HistoryRange
    var span: ClosedRange<Date>
    var ceiling: Double?
    var fills = false
    var average: (String) -> Double?
    var format: (Double) -> String
    var axis: ((Double) -> String)?
    /// Given only where the tracks add up to a total.
    var showsShares: Binding<Bool>?
    @Binding var selected: Date?

    @ScaledMetric(relativeTo: .footnote) private var height = 150.0

    static func pick(_ tracks: [HistoryTrack], _ date: Date) -> HistoryTrack.Point? { tracks.lazy.compactMap { $0.point(at: date) }.first }

    var body: some View {
        let picked = selected.flatMap { Self.pick(tracks, $0) }
        let top = ceiling ?? max((tracks.flatMap(\.points).map(\.value).max() ?? 0) * 1.1, 1)
        VStack(alignment: .leading, spacing: 10) {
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
            .historyAxes(span, axis)
            .chartYScale(domain: 0...top)
            .dateSelection($selected)
            .frame(height: height)
            KeyRows(tracks: tracks, amounts: tracks.map { track in picked.map { track.point(at: $0.middle)?.value } ?? average(track.id) },
                    color: color, isDashed: isDashed, showsShares: showsShares, format: format)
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
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: isDashed(track.id) ? .butt : .round, lineJoin: .round, dash: isDashed(track.id) ? [5, 4] : []))
                    .interpolationMethod(.monotone)
            }
        }
    }
}

/// The values below a chart. A tap switches all of them between amounts and shares of their total.
private struct KeyRows: View {
    var tracks: [HistoryTrack]
    var amounts: [Double?]
    var color: (String) -> Color
    var isDashed: (String) -> Bool = { _ in false }
    var showsShares: Binding<Bool>?
    var format: (Double) -> String

    var body: some View {
        // One track is always 100%.
        if let showsShares, tracks.count > 1 {
            rows(showsShares.wrappedValue)
                .contentShape(.rect)
                .onTapGesture { withAnimation(.snappy) { showsShares.wrappedValue.toggle() } }
                .accessibilityElement(children: .contain)
                .accessibilityAction(named: showsShares.wrappedValue ? "Show amounts" : "Show percentages") { showsShares.wrappedValue.toggle() }
        } else {
            rows(false)
        }
    }

    private func rows(_ asShares: Bool) -> some View {
        let total = amounts.reduce(0) { $0 + ($1 ?? 0) }
        return VStack(spacing: 6) {
            ForEach(Array(zip(tracks, amounts)), id: \.0.id) { track, amount in
                KeyRow(color: color(track.id), name: track.name, isEstimate: track.isEstimate, isDashed: isDashed(track.id),
                       value: amount.map { asShares ? Units.share($0, of: total) : format($0) } ?? "–")
            }
        }
    }
}

struct KeyRow: View {
    var color: Color
    var name: String
    var isEstimate = false
    var isDashed = false
    var value: String

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if isDashed {
                    HStack(spacing: 2) {
                        Rectangle().fill(color).frame(width: 4, height: 2)
                        Rectangle().fill(color).frame(width: 4, height: 2)
                    }
                } else {
                    RoundedRectangle(cornerRadius: 2).fill(color.opacity(isEstimate ? 0.6 : 1)).frame(width: 10, height: 10)
                }
            }
            .accessibilityHidden(true)
            Text(name).foregroundStyle(Theme.text)
            if isEstimate { Text("est.").foregroundStyle(Theme.caution).accessibilityLabel("estimated") }
            Spacer(minLength: 8)
            Text(value).foregroundStyle(Theme.text).contentTransition(.numericText())
        }
        .font(.figure)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }
}

extension View {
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

    func historyAxes(_ span: ClosedRange<Date>, _ label: ((Double) -> String)? = nil) -> some View {
        let step = AxisStep(span)
        return chartXScale(domain: span)
            .chartXAxis {
                AxisMarks(values: step.values(span)) { mark in
                    AxisGridLine().foregroundStyle(Theme.unlit)
                    if span.upperBound.timeIntervalSince(mark.as(Date.self) ?? .distantPast) > step.margin {
                        AxisValueLabel(format: step.format, centered: step.isCentered).foregroundStyle(Theme.dim)
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { mark in
                    AxisGridLine().foregroundStyle(Theme.unlit)
                    if let label, let value = mark.as(Double.self) {
                        AxisValueLabel(label(value)).foregroundStyle(Theme.dim)
                    } else {
                        AxisValueLabel().foregroundStyle(Theme.dim)
                    }
                }
            }
    }
}

private struct AxisStep {
    var unit: Calendar.Component
    var count: Int
    var format: Date.FormatStyle
    var margin = 0.0
    var isCentered = false

    func values(_ span: ClosedRange<Date>) -> [Date] {
        let calendar = Calendar.current
        var date = calendar.startOfDay(for: span.lowerBound)
        if unit == .month { date = calendar.dateInterval(of: .month, for: date)?.start ?? date }
        var dates: [Date] = []
        while date <= span.upperBound {
            if date >= span.lowerBound { dates.append(date) }
            let next = calendar.date(byAdding: unit, value: count, to: date)
            guard let next, next > date else { break }
            date = next
        }
        return dates
    }

    init(_ span: ClosedRange<Date>) {
        switch span.upperBound.timeIntervalSince(span.lowerBound) / 3600 {
        case ...7: (unit, count, format, margin) = (.hour, 2, .dateTime.hour(), 1200)
        case ...30: (unit, count, format) = (.hour, 6, .dateTime.hour())
        case ...60: (unit, count, format, margin) = (.hour, 12, .dateTime.weekday(.abbreviated).hour(), 14400)
        case ...220: (unit, count, format, isCentered) = (.day, 1, .dateTime.weekday(.abbreviated), true)
        case ...1000: (unit, count, format, margin) = (.day, 7, .dateTime.month(.abbreviated).day(), 3 * 86400)
        default: (unit, count, format) = (.month, 2, .dateTime.month(.abbreviated))
        }
    }
}

extension HistoryRange {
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
