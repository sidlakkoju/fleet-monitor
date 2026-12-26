import Foundation

struct TimeSeries: Equatable, Sendable {
    static let window = 150.0
    static let hold = 5.0

    struct Point: Equatable, Sendable {
        var time: Double
        var value: Double
    }

    private(set) var points: [Point] = []

    mutating func append(_ value: Double, at date: Date) {
        let time = date.timeIntervalSince1970
        if let last = points.last {
            if time < last.time - 2 { points = [] } else if time <= last.time { return }
        }
        points.append(Point(time: time, value: value))
        let cutoff = time - Self.window - Self.hold
        if let keep = points.firstIndex(where: { $0.time >= cutoff }), keep > 0 { points.removeFirst(keep) }
    }

    var latest: Double? { points.last?.value }
    var peak: Double { points.map(\.value).max() ?? 0 }

    func columns(_ count: Int) -> [Double?] {
        var result = [Double?](repeating: nil, count: count)
        guard count > 0, let last = points.last else { return result }
        let end = Int(last.time)
        var previous: (slot: Int, point: Point)?
        for point in points {
            let slot = Int(point.time) - end + count - 1
            if let previous, point.time - previous.point.time <= Self.hold {
                for gap in stride(from: max(previous.slot + 1, 0), to: slot, by: 1) { result[gap] = previous.point.value }
            }
            if slot >= 0 { result[slot] = max(result[slot] ?? 0, point.value) }
            previous = (slot, point)
        }
        return result
    }
}

enum Track: Hashable, Sendable {
    case cpu, memory, swap, diskRead, diskWrite, netDown, netUp, power
    case gpu(Int)
    case interfaceDown(String)
    case interfaceUp(String)
}

struct History: Equatable, Sendable {
    private var tracks: [Track: TimeSeries] = [:]

    subscript(track: Track) -> TimeSeries { tracks[track] ?? TimeSeries() }

    mutating func record(_ sample: Sample) {
        func add(_ track: Track, _ value: Double) { tracks[track, default: TimeSeries()].append(value, at: sample.time) }
        add(.cpu, sample.cpu.total)
        add(.memory, sample.mem.usedPercent)
        add(.swap, sample.mem.swapPercent)
        add(.diskRead, sample.diskRead)
        add(.diskWrite, sample.diskWrite)
        add(.netDown, sample.netDown)
        add(.netUp, sample.netUp)
        if let energy = sample.energy { add(.power, energy.watts) }
        for (index, gpu) in sample.gpus.enumerated() { add(.gpu(index), gpu.util) }
        for interface in sample.net {
            add(.interfaceDown(interface.name), interface.rx)
            add(.interfaceUp(interface.name), interface.tx)
        }
    }
}
