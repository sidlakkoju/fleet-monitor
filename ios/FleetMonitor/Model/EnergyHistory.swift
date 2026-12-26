import Foundation

enum HistoryRange: String, CaseIterable, Identifiable, Sendable {
    case day, week, month, year

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var caption: String {
        switch self {
        case .day: "last 24 hours"
        case .week: "last 7 days"
        case .month: "last 30 days"
        case .year: "last 12 months"
        }
    }

    var barUnit: Calendar.Component {
        switch self {
        case .day: .hour
        case .week, .month: .day
        case .year: .month
        }
    }
}

struct EnergyHistory: Decodable, Equatable, Sendable {
    var v: Int
    var start: Double
    var end: Double
    var since: Double?
    var parts: [Part]
    var now: Now?
    var total: Bucket?
    var series: [Bucket]
    var bars: [Bucket]

    struct Part: Decodable, Equatable, Sendable, Identifiable {
        var id: String
        var name: String
        var source: String
        var measured: Bool
    }

    struct Now: Decodable, Equatable, Sendable {
        var watts: Double
        var power: String?

        var stateText: String? {
            switch power {
            case "battery": "on battery"
            case "charging": "charging"
            case "ac": "plugged in"
            default: nil
            }
        }
    }

    struct Bucket: Decodable, Equatable, Sendable {
        var t: Double
        var end: Double
        var secs: Double
        var cpu: Double
        var cpuMax: Double
        var mem: Double
        var gpu: Double?
        var power: Power?
        var battery: Battery?

        var wh: Double { power?.wh.values.reduce(0, +) ?? 0 }
    }

    struct Power: Decodable, Equatable, Sendable {
        var secs: Double
        var watts: Double
        var peak: Double
        var wh: [String: Double]
    }

    struct Battery: Decodable, Equatable, Sendable {
        var secs: Double
        var wh: Double
        var chargeSecs: Double
    }

    static func decode(_ data: Data) throws -> EnergyHistory { try JSONDecoder().decode(EnergyHistory.self, from: data) }

    var span: ClosedRange<Date> { Date(timeIntervalSince1970: start)...Date(timeIntervalSince1970: max(end, start + 1)) }

    /// Watt-hours a month would take if it went on like the logged part of this
    /// range, time asleep included. Nil until an hour has been logged.
    func monthlyWh(at now: Date) -> Double? {
        guard let since, let total, total.power != nil else { return nil }
        let hours = (min(now.timeIntervalSince1970, end) - max(start, since)) / 3600
        return hours >= 1 ? total.wh / hours * 730.5 : nil
    }
}

/// One line or one colour of a stacked bar.
struct HistoryTrack: Identifiable, Equatable, Sendable {
    struct Point: Equatable, Sendable, Identifiable {
        var start: Date
        var end: Date
        var value: Double
        var id: Date { start }
        var middle: Date { start + end.timeIntervalSince(start) / 2 }
    }

    var id: String
    var name: String
    var isEstimate = false
    var points: [Point]

    init(id: String, name: String, points: [Point]) {
        self.id = id
        self.name = name
        self.points = points
    }

    init(id: String, name: String, isEstimate: Bool = false, buckets: [EnergyHistory.Bucket], value: (EnergyHistory.Bucket) -> Double?) {
        self.id = id
        self.name = name
        self.isEstimate = isEstimate
        points = buckets.compactMap { bucket in
            value(bucket).map { Point(start: Date(timeIntervalSince1970: bucket.t), end: Date(timeIntervalSince1970: bucket.end), value: $0) }
        }
    }

    func span(within span: ClosedRange<Date>) -> ClosedRange<Date> {
        guard let first = points.first?.start, first > span.lowerBound else { return span }
        return min(first, span.upperBound - 3600)...span.upperBound
    }

    /// The points split where the agent logged nothing, so a line does not
    /// cross a night asleep.
    var runs: [[Point]] {
        points.reduce(into: []) { runs, point in
            if let last = runs.last?.last, last.end == point.start { runs[runs.count - 1].append(point) } else { runs.append([point]) }
        }
    }

    func point(at date: Date) -> Point? { points.first { $0.start <= date && date < $0.end } }
    var sum: Double { points.reduce(0) { $0 + $1.value } }
}

enum Electricity {
    static let key = "electricityPrice"
    static let usual = 0.30 // $/kWh, about what Southern California pays

    static func parse(_ text: String) -> Double? {
        let clean = text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        guard let value = Double(clean), value.isFinite, (0...100).contains(value) else { return nil }
        return value
    }
}
