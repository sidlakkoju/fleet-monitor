import Foundation

struct Sample: Decodable, Equatable, Sendable {
    var version: Int
    var time: Date
    var detail: Bool
    var host: Host
    var cpu: CPU
    var mem: Memory
    var disks: [Disk]
    var diskIO: [DiskIO]
    var net: [Interface]
    var battery: Battery?
    var gpus: [GPU]
    var temps: [Temperature]
    var fans: [Fan]
    var procs: ProcessList?
    var energy: Energy?

    static let supportedVersion = 1
}

extension Sample {
    enum CodingKeys: String, CodingKey {
        case version = "v", time = "ts", detail, host, cpu, mem, disks, diskIO, net, battery, gpus, temps, fans, procs, energy
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        time = Date(timeIntervalSince1970: try c.decode(Double.self, forKey: .time) / 1000)
        detail = try c.decodeIfPresent(Bool.self, forKey: .detail) ?? false
        host = try c.decode(Host.self, forKey: .host)
        cpu = try c.decode(CPU.self, forKey: .cpu)
        mem = try c.decode(Memory.self, forKey: .mem)
        disks = try c.decodeIfPresent([Disk].self, forKey: .disks) ?? []
        diskIO = try c.decodeIfPresent([DiskIO].self, forKey: .diskIO) ?? []
        net = try c.decodeIfPresent([Interface].self, forKey: .net) ?? []
        battery = try c.decodeIfPresent(Battery.self, forKey: .battery)
        gpus = try c.decodeIfPresent([GPU].self, forKey: .gpus) ?? []
        temps = try c.decodeIfPresent([Temperature].self, forKey: .temps) ?? []
        fans = try c.decodeIfPresent([Fan].self, forKey: .fans) ?? []
        procs = try c.decodeIfPresent(ProcessList.self, forKey: .procs)
        energy = try c.decodeIfPresent(Energy.self, forKey: .energy)
    }

    static func decode(_ data: Data) throws -> Sample {
        try JSONDecoder().decode(Sample.self, from: data)
    }
}

extension Sample {
    struct Energy: Decodable, Equatable, Sendable {
        var watts: Double
        var todayWh: Double
    }

    struct Host: Decodable, Equatable, Sendable {
        var name: String
        var os: String
        var osName: String
        var kernel: String
        var cpuModel: String
        var uptime: Double
        var agent: String
    }

    struct CPU: Decodable, Equatable, Sendable {
        var total: Double
        var cores: [Double]
        var freqMHz: Double?
        var load: [Double]
    }

    struct Memory: Decodable, Equatable, Sendable {
        var total: Double
        var used: Double
        var available: Double
        var cached: Double
        var swapTotal: Double
        var swapUsed: Double

        var usedPercent: Double { percent(used, of: total) }
        var swapPercent: Double { percent(swapUsed, of: swapTotal) }
    }

    struct Disk: Decodable, Equatable, Sendable, Identifiable {
        var mount: String
        var device: String
        var fs: String
        var total: Double
        var used: Double
        var free: Double

        var id: String { mount }
        var usedPercent: Double { percent(total - free, of: total) }
    }

    struct DiskIO: Decodable, Equatable, Sendable, Identifiable {
        var device: String
        var read: Double
        var write: Double

        var id: String { device }
    }

    struct Interface: Decodable, Equatable, Sendable, Identifiable {
        var name: String
        var rx: Double
        var tx: Double
        var rxTotal: Double
        var txTotal: Double
        var virtual: Bool

        var id: String { name }
    }

    struct Battery: Decodable, Equatable, Sendable {
        var percent: Double
        var state: String
        var minutes: Double?
        var watts: Double?
        var cycles: Int?
        var healthPc: Double?

        var isDischarging: Bool { state == "discharging" }
        var stateText: String {
            switch state {
            case "charging": "charging"
            case "discharging": "on battery"
            case "full": "full"
            case "ac": "plugged in"
            default: state
            }
        }
    }

    struct GPU: Decodable, Equatable, Sendable {
        var name: String
        var util: Double
        var memUsed: Double?
        var memTotal: Double?
        var unified: Bool?
        var tempC: Double?
        var watts: Double?
        var wattsLimit: Double?
        var fanPc: Double?
        var clockMHz: Double?
    }

    struct Temperature: Decodable, Equatable, Sendable {
        var label: String
        var c: Double
    }

    struct Fan: Decodable, Equatable, Sendable {
        var label: String
        var rpm: Double
    }

    struct ProcessList: Decodable, Equatable, Sendable {
        var total: Int
        var top: [Process]
    }

    struct Process: Decodable, Equatable, Sendable, Identifiable {
        var pid: Int
        var name: String
        var user: String
        var cpu: Double
        var mem: Double

        var id: Int { pid }
    }
}

extension Sample.Host {
    enum CodingKeys: String, CodingKey {
        case name, os, osName, kernel, cpuModel, uptime, agent
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        os = try c.decodeIfPresent(String.self, forKey: .os) ?? ""
        osName = try c.decodeIfPresent(String.self, forKey: .osName) ?? ""
        kernel = try c.decodeIfPresent(String.self, forKey: .kernel) ?? ""
        cpuModel = try c.decodeIfPresent(String.self, forKey: .cpuModel) ?? ""
        uptime = try c.decodeIfPresent(Double.self, forKey: .uptime) ?? 0
        agent = try c.decodeIfPresent(String.self, forKey: .agent) ?? ""
    }
}

extension Sample {
    var physicalNet: [Interface] { net.filter { !$0.virtual } }
    var netDown: Double { physicalNet.reduce(0) { $0 + $1.rx } }
    var netUp: Double { physicalNet.reduce(0) { $0 + $1.tx } }
    var diskRead: Double { diskIO.reduce(0) { $0 + $1.read } }
    var diskWrite: Double { diskIO.reduce(0) { $0 + $1.write } }
    var mainDisk: Disk? { disks.first { $0.mount == "/" } ?? disks.max { $0.total < $1.total } }
}

private func percent(_ part: Double, of whole: Double) -> Double {
    whole > 0 ? min(max(part / whole * 100, 0), 100) : 0
}
