import Foundation

enum Units {
    static let kib = 1024.0
    static let mib = 1024.0 * 1024
    static let gib = 1024.0 * 1024 * 1024
    static let tib = gib * 1024

    private static let locale = Locale(identifier: "en_US_POSIX")

    static func fixed(_ value: Double, _ digits: Int) -> String {
        String(format: "%.\(digits)f", locale: locale, value)
    }

    static func percent(_ value: Double) -> String {
        guard value.isFinite else { return "  –%" }
        return "\(Int(value.rounded()))%".leftPad(4)
    }

    static func bytes(_ value: Double) -> String {
        let (number, unit) = scaled(value)
        return number + " " + unit.rightPad(3)
    }

    static func rate(_ value: Double) -> String {
        let (number, unit) = scaled(value)
        return number + " " + (unit + "/s").rightPad(5)
    }

    private static func scaled(_ value: Double) -> (String, String) {
        guard value.isFinite, value > 0 else { return ("   0", "B") }
        let units = ["B", "KiB", "MiB", "GiB", "TiB", "PiB"]
        var amount = value
        var unit = 0
        while amount >= 999.5, unit < units.count - 1 {
            amount /= 1024
            unit += 1
        }
        let digits = unit == 0 ? 0 : amount < 9.995 ? 2 : amount < 99.95 ? 1 : 0
        return (fixed(amount, digits).leftPad(4), units[unit])
    }

    static func load(_ value: Double) -> String { fixed(value, value < 99.995 ? 2 : 1).leftPad(5) }

    static func frequency(_ mhz: Double) -> String {
        mhz >= 1000 ? fixed(mhz / 1000, 2) + " GHz" : fixed(mhz, 0) + " MHz"
    }

    static func celsius(_ value: Double) -> String { (fixed(value, 0) + "°C").leftPad(5) }
    static func watts(_ value: Double) -> String { fixed(value, abs(value) < 99.95 ? 1 : 0).leftPad(4) + " W" }

    static func energy(_ wh: Double) -> String {
        guard wh.isFinite else { return "–" }
        if wh < 999.5 { return fixed(wh, wh < 9.95 ? 1 : 0) + " Wh" }
        let kwh = wh / 1000
        return fixed(kwh, kwh < 9.995 ? 2 : kwh < 99.95 ? 1 : 0) + " kWh"
    }

    static func axisPercent(_ value: Double) -> String { fixed(value, 0) + "%" }

    /// A part of a total, such as `84%`. One too small to round to 1% is not shown as nothing.
    static func share(_ value: Double, of total: Double) -> String {
        guard value.isFinite, total.isFinite, total > 0 else { return "–" }
        let percent = value / total * 100
        return percent > 0 && percent < 0.5 ? "<1%" : fixed(percent, 0) + "%"
    }

    static func tokens(_ count: Double) -> String {
        guard count.isFinite, count > 0 else { return "0" }
        let units = ["", "K", "M", "B", "T"]
        var amount = count
        var unit = 0
        while amount >= 999.5, unit < units.count - 1 {
            amount /= 1000
            unit += 1
        }
        var text = fixed(amount, unit == 0 ? 0 : amount < 9.995 ? 2 : amount < 99.95 ? 1 : 0)
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return text + units[unit]
    }

    static func money(_ dollars: Double) -> String {
        guard dollars.isFinite else { return "–" }
        if dollars > 0, dollars < 0.005 { return "<$0.01" }
        return "$" + fixed(dollars, dollars < 999.5 ? 2 : 0)
    }

    static func processCPU(_ value: Double) -> String { fixed(value, value < 999.95 ? 1 : 0).leftPad(5) }

    static func duration(_ seconds: Double) -> String {
        let minutes = Int(max(seconds, 0)) / 60
        let days = minutes / 1440, hours = minutes / 60 % 24, rest = minutes % 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(rest)m" }
        return "\(rest)m"
    }

    static func ago(_ seconds: Double) -> String {
        seconds < 60 ? "\(Int(max(seconds, 0)))s ago" : duration(seconds) + " ago"
    }
}

extension String {
    func leftPad(_ width: Int) -> String {
        count >= width ? self : String(repeating: " ", count: width - count) + self
    }

    func rightPad(_ width: Int) -> String {
        count >= width ? self : self + String(repeating: " ", count: width - count)
    }

    var trimmed: String { trimmingCharacters(in: .whitespaces) }
}
