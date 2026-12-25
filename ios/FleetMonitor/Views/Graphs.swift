import SwiftUI

struct DotGraph: View {
    enum Tint: Equatable {
        case load
        case accent(Color)
    }

    var series: TimeSeries
    var ceiling: Double
    var tint: Tint
    var hangsDown = false

    @Environment(\.displayScale) private var scale

    var body: some View {
        Canvas { context, size in
            let pitch = max((size.width * scale / 120).rounded(.down) / scale, 1)
            let count = min(Int((size.width + pitch * 0.3) / pitch), Int(TimeSeries.window))
            let dot = max((pitch * scale * 0.7).rounded() / scale, 1 / scale)
            let rows = max(Int(size.height / pitch), 1)
            let left = size.width - pitch * CGFloat(count) + pitch - dot
            let values = series.columns(count)
            var floor = Path()
            for column in values.indices where values[column] == nil {
                floor.addRect(CGRect(x: left + CGFloat(column) * pitch, y: hangsDown ? 0 : size.height - pitch, width: dot, height: dot))
            }
            context.fill(floor, with: .color(Theme.unlit))
            var layers = [Path](repeating: Path(), count: rows)
            for (column, value) in values.enumerated() {
                guard let value else { continue }
                let share = ceiling > 0 ? min(max(value / ceiling, 0), 1) : 0
                let lit = max(Int((share * Double(rows)).rounded()), 1)
                for row in 0..<lit {
                    let y = hangsDown ? CGFloat(row) * pitch : size.height - CGFloat(row + 1) * pitch
                    layers[row].addRect(CGRect(x: left + CGFloat(column) * pitch, y: y, width: dot, height: dot))
                }
            }
            for (row, path) in layers.enumerated() where !path.isEmpty {
                let height = Double(row) / Double(max(rows - 1, 1))
                switch tint {
                case .load: context.fill(path, with: .color(Theme.ramp(height)))
                case .accent(let color): context.fill(path, with: .color(color.opacity(0.45 + 0.55 * height)))
                }
            }
        }
    }
}

struct LoadGraph: View {
    var name: String
    var series: TimeSeries
    @ScaledMetric(relativeTo: .footnote) private var height = 84.0

    var body: some View {
        DotGraph(series: series, ceiling: 100, tint: .load)
            .frame(height: height)
            .background(alignment: .center) { Rectangle().fill(Theme.unlit).frame(height: 1) }
            .accessibilityElement()
            .accessibilityLabel("\(name) graph, last 2 minutes")
            .accessibilityValue("now \(Units.percent(series.latest ?? 0).trimmed), peak \(Units.percent(series.peak).trimmed)")
    }
}

struct FlowGraph: View {
    struct Lane {
        var name: String
        var symbol: String
        var series: TimeSeries
        var color: Color
    }

    var up: Lane
    var down: Lane
    @ScaledMetric(relativeTo: .footnote) private var height = 40.0

    var body: some View {
        VStack(spacing: 2) {
            row(up)
            graph(up, hangsDown: false)
            Rectangle().fill(Theme.unlit).frame(height: 1)
            graph(down, hangsDown: true)
            row(down)
        }
    }

    private func graph(_ lane: Lane, hangsDown: Bool) -> some View {
        DotGraph(series: lane.series, ceiling: Self.ceiling(lane.series.peak), tint: .accent(lane.color), hangsDown: hangsDown)
            .frame(height: height)
            .accessibilityElement()
            .accessibilityLabel("\(lane.name) graph, last 2 minutes")
            .accessibilityValue("now \(Units.rate(lane.series.latest ?? 0).trimmed), peak \(Units.rate(lane.series.peak).trimmed)")
    }

    private func row(_ lane: Lane) -> some View {
        HStack(spacing: 6) {
            Image(systemName: lane.symbol).foregroundStyle(lane.color).accessibilityHidden(true)
            Text(lane.name).foregroundStyle(Theme.dim)
            Text(Units.rate(lane.series.latest ?? 0)).foregroundStyle(Theme.text)
            Spacer(minLength: 4)
            Text("peak \(Units.rate(lane.series.peak))").foregroundStyle(Theme.dim).font(.small)
        }
        .font(.figure)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .accessibilityHidden(true)
    }

    static func ceiling(_ peak: Double) -> Double {
        var top = 64 * Units.kib
        while top < peak { top *= 2 }
        return top
    }
}

struct BlockMeter: View {
    var percent: Double
    var color: Color?
    var height: CGFloat = 9

    var body: some View {
        Canvas { context, size in
            let count = max(Int((size.width + 2) / 7), 4)
            let step = (size.width + 2) / CGFloat(count)
            let filled = min(max(percent / 100, 0), 1) * Double(count)
            for index in 0..<count {
                let rect = CGRect(x: CGFloat(index) * step, y: 0, width: step - 2, height: size.height)
                let block = Path(roundedRect: rect, cornerRadius: 1.5)
                context.fill(block, with: .color(Theme.unlit))
                let share = min(max(filled - Double(index), 0), 1)
                guard share > 0.02 else { continue }
                let base = color ?? Theme.ramp(Double(index) / Double(max(count - 1, 1)))
                context.fill(block, with: .color(base.opacity(share < 1 ? 0.25 + 0.75 * share : 1)))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct MeterRow: View {
    var label: String
    var percent: Double
    var detail: String
    var spoken: String?
    var color: Color?

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(label).foregroundStyle(Theme.dim)
                        Spacer()
                        Text(Units.percent(percent))
                    }
                    BlockMeter(percent: percent, color: color, height: 12)
                    if !detail.isEmpty { Text(detail.trimmed).foregroundStyle(Theme.dim) }
                }
            } else {
                HStack(spacing: 8) {
                    Text(label.rightPad(4)).foregroundStyle(Theme.dim).fixedSize()
                    BlockMeter(percent: percent, color: color)
                    Text(Units.percent(percent)).fixedSize()
                    if !detail.isEmpty { Text(detail).foregroundStyle(Theme.dim).font(.small).fixedSize() }
                }
            }
        }
        .font(.figure)
        .foregroundStyle(Theme.text)
        .lineLimit(1)
        .accessibilityElement()
        .accessibilityLabel(spoken ?? label)
        .accessibilityValue("\(Units.percent(percent).trimmed), \(detail.trimmed)")
    }
}
