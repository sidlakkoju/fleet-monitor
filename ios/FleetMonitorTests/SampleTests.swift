import Foundation
import Testing
@testable import FleetMonitor

func sampleJSON(cores: Int = 4, load: Double = 1, total: Double = 16, available: Double = 8, disks: String = "[]", extra: String = "") -> Data {
    let gib = 1_073_741_824.0
    let list = Array(repeating: "10.5", count: cores).joined(separator: ",")
    return Data("""
    {"v":1,"ts":1798163172000,"detail":false,
     "host":{"name":"box","os":"linux","osName":"Arch Linux","kernel":"7.3","cpuModel":"CPU","uptime":86400,"agent":"0.1.0"},
     "cpu":{"total":12.5,"cores":[\(list)],"load":[\(load),1.0,0.9]},
     "mem":{"total":\(Int(total * gib)),"used":\(Int((total - available) * gib)),"available":\(Int(available * gib)),"cached":0,"swapTotal":0,"swapUsed":0},
     "disks":\(disks),"diskIO":[],"net":[]\(extra)}
    """.utf8)
}

func disk(_ mount: String, total: Double, free: Double) -> String {
    let gib = 1_073_741_824.0
    return "{\"mount\":\"\(mount)\",\"device\":\"d\",\"fs\":\"btrfs\",\"total\":\(Int(total * gib)),\"used\":\(Int((total - free) * gib)),\"free\":\(Int(free * gib))}"
}

struct SampleTests {
    @Test func lightSampleHasNoOptionalSections() throws {
        let sample = try Sample.decode(sampleJSON())
        #expect(sample.time.timeIntervalSince1970 == 1_798_163_172)
        #expect(sample.cpu.freqMHz == nil)
        #expect(sample.cpu.cores.count == 4)
        #expect(sample.battery == nil)
        #expect(sample.gpus.isEmpty && sample.temps.isEmpty && sample.fans.isEmpty)
        #expect(sample.procs == nil)
    }

    @Test func fullSampleDecodesAndIgnoresUnknownFields() throws {
        let extra = """
        ,"future":{"a":[1,null]},"battery":{"percent":80,"state":"discharging","minutes":240,"watts":9.5,"new":1},
        "gpus":[{"name":"RTX","util":13,"memUsed":10,"memTotal":20,"tempC":30,"watts":86,"wattsLimit":360,"fanPc":0,"clockMHz":2600,"x":true},{"name":"iGPU","util":0}],
        "temps":[{"label":"CPU package","c":64}],"fans":[{"label":"Fan 1","rpm":1987}],
        "procs":{"total":812,"top":[{"pid":1,"name":"blender","user":"alex","cpu":143.2,"mem":18446744073709551615}]}
        """
        let sample = try Sample.decode(sampleJSON(extra: extra))
        #expect(sample.battery?.minutes == 240)
        #expect(sample.battery?.cycles == nil)
        #expect(sample.gpus.count == 2)
        #expect(sample.gpus[1].memTotal == nil)
        #expect(sample.gpus[1].unified == nil)
        #expect(sample.temps.first?.c == 64)
        #expect(sample.procs?.top.first?.cpu == 143.2)
    }

    @Test func missingRequiredSectionFails() {
        #expect(throws: DecodingError.self) { try Sample.decode(Data(#"{"v":1,"ts":1}"#.utf8)) }
    }

    @Test func otherProtocolVersionIsAnAgentError() {
        let error = #expect(throws: AgentProblem.self) { try AgentClient.read(Data(#"{"v":2,"stuff":1}"#.utf8)) }
        #expect(error == .agent("It speaks protocol 2; this app needs 1."))
    }

    @Test func totalsSkipVirtualInterfaces() throws {
        let net = """
        {"v":1,"ts":1,"host":{"name":"a"},"cpu":{"total":0,"cores":[],"load":[0,0,0]},
         "mem":{"total":0,"used":0,"available":0,"cached":0,"swapTotal":0,"swapUsed":0},
         "net":[{"name":"eth0","rx":100,"tx":10,"rxTotal":0,"txTotal":0,"virtual":false},
                {"name":"wlan0","rx":5,"tx":1,"rxTotal":0,"txTotal":0,"virtual":false},
                {"name":"tailscale0","rx":90,"tx":9,"rxTotal":0,"txTotal":0,"virtual":true}]}
        """
        let sample = try Sample.decode(Data(net.utf8))
        #expect(sample.netDown == 105)
        #expect(sample.netUp == 11)
        #expect(sample.mem.usedPercent == 0)
        #expect(sample.warnings.isEmpty)
    }
}

struct WarningTests {
    private func warnings(load: Double = 1, available: Double = 8, disks: String = "[]", battery: String? = nil) throws -> [Warning] {
        try Sample.decode(sampleJSON(load: load, available: available, disks: disks, extra: battery.map { ",\"battery\":\($0)" } ?? "")).warnings
    }

    @Test func quietMachineHasNone() throws {
        #expect(try warnings(disks: "[\(disk("/", total: 500, free: 200))]").isEmpty)
    }

    @Test(arguments: [(4.99, nil), (5.0, Warning.Level.caution), (7.99, .caution), (8.0, .critical)] as [(Double, Warning.Level?)])
    func load(value: Double, level: Warning.Level?) throws {
        #expect(try warnings(load: value).first?.level == level)
    }

    @Test(arguments: [(1.61, nil), (1.59, Warning.Level.caution), (0.79, .critical)] as [(Double, Warning.Level?)])
    func memory(available: Double, level: Warning.Level?) throws {
        #expect(try warnings(available: available).first?.level == level)
    }

    @Test(arguments: [(500.0, 51.0, nil), (500, 49, Warning.Level.caution), (400, 19, .critical), (4000, 150, nil), (4000, 90, .caution)] as [(Double, Double, Warning.Level?)])
    func disks(total: Double, free: Double, level: Warning.Level?) throws {
        #expect(try warnings(disks: "[\(disk("/data", total: total, free: free))]").first?.level == level)
    }

    @Test func battery() throws {
        #expect(try warnings(battery: #"{"percent":21,"state":"discharging"}"#).isEmpty)
        #expect(try warnings(battery: #"{"percent":20,"state":"discharging"}"#).first?.level == .caution)
        #expect(try warnings(battery: #"{"percent":10,"state":"discharging"}"#).first?.level == .critical)
        #expect(try warnings(battery: #"{"percent":5,"state":"charging"}"#).isEmpty)
    }

    @Test func criticalComesFirst() throws {
        let found = try warnings(load: 6, available: 0.5, disks: "[\(disk("/", total: 400, free: 30))]")
        #expect(found.map(\.kind) == [.memory, .load, .disk("/")])
    }
}
