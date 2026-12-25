import Foundation

struct Warning: Equatable, Identifiable, Sendable {
    enum Kind: Equatable, Sendable { case load, memory, disk(String), battery }
    enum Level: Int, Comparable, Sendable {
        case caution, critical
        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    var kind: Kind
    var level: Level
    var text: String

    var id: String { text }
}

enum Limits {
    static let loadPerCore = (caution: 1.25, critical: 2.0)
    static let memoryAvailable = (caution: 0.10, critical: 0.05)
    static let diskFree = (caution: 0.10, critical: 0.05)
    static let diskFreeBytes = (caution: 100 * Units.gib, critical: 25 * Units.gib)
    static let battery = (caution: 20.0, critical: 10.0)
}

extension Sample {
    var warnings: [Warning] {
        var found: [Warning] = []

        if let load = cpu.load.first, !cpu.cores.isEmpty {
            let perCore = load / Double(cpu.cores.count)
            if perCore >= Limits.loadPerCore.caution {
                found.append(Warning(kind: .load, level: perCore >= Limits.loadPerCore.critical ? .critical : .caution,
                                     text: "High load: \(Units.load(load).trimmed) on \(cpu.cores.count) cores"))
            }
        }

        if mem.total > 0 {
            let share = mem.available / mem.total
            if share < Limits.memoryAvailable.caution {
                found.append(Warning(kind: .memory, level: share < Limits.memoryAvailable.critical ? .critical : .caution,
                                     text: "Low memory: \(Units.bytes(mem.available).trimmed) available"))
            }
        }

        for disk in disks where disk.total > 0 {
            let share = disk.free / disk.total
            if share < Limits.diskFree.caution, disk.free < Limits.diskFreeBytes.caution {
                let critical = share < Limits.diskFree.critical && disk.free < Limits.diskFreeBytes.critical
                found.append(Warning(kind: .disk(disk.mount), level: critical ? .critical : .caution,
                                     text: "Disk nearly full: \(disk.mount), \(Units.bytes(disk.free).trimmed) free"))
            }
        }

        if let battery, battery.isDischarging, battery.percent <= Limits.battery.caution {
            found.append(Warning(kind: .battery, level: battery.percent <= Limits.battery.critical ? .critical : .caution,
                                 text: "Low battery: \(Units.percent(battery.percent).trimmed)"))
        }

        return found.enumerated()
            .sorted { ($1.element.level, $0.offset) < ($0.element.level, $1.offset) }
            .map(\.element)
    }
}
