import Foundation

actor LocalMac: LocalSource {
    nonisolated let name = LocalMac.hostName()

    private struct Count {
        var incoming: UInt64
        var outgoing: UInt64
    }

    private struct Counters {
        var at = ContinuousClock.now
        var cores: [fm_core]
        var net: [(name: String, count: Count)]
        var disks: [(id: UInt64, name: String, count: Count)]
    }

    private static let shortest = Duration.milliseconds(250)
    private static let longest = Duration.seconds(15)

    private var last: Counters?
    private var images: [String: Bool] = [:]

    nonisolated func hosts() -> Set<String> {
        var hosts: Set = [name.lowercased(), "localhost", "127.0.0.1"]
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return hosts }
        defer { freeifaddrs(list) }
        for entry in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let address = entry?.pointee.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(MemoryLayout<sockaddr_in>.size), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            hosts.insert(Self.string(text))
        }
        return hosts
    }

    func sample(detail: Bool) async throws(AgentProblem) -> Sample {
        while true {
            if last == nil || ContinuousClock.now - last!.at > Self.longest { last = try readCounters() }
            let wait = Self.shortest - (ContinuousClock.now - last!.at)
            if wait <= .zero { break }
            do { try await Task.sleep(for: wait) } catch { throw .unreachable(.dropped) }
        }
        let before = last!
        let now = try readCounters()
        last = now
        let elapsed = now.at - before.at
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        return Sample(version: Sample.supportedVersion, time: .now, detail: detail, host: host(), cpu: cpu(from: before, to: now),
                      mem: try memory(), disks: disks(), diskIO: diskIO(from: before, to: now, seconds: seconds),
                      net: net(from: before, to: now, seconds: seconds), battery: battery(), gpus: detail ? gpus() : [],
                      temps: [], fans: [], procs: nil)
    }

    private func readCounters() throws(AgentProblem) -> Counters {
        var cores = [fm_core](repeating: fm_core(), count: 256)
        let coreCount = Int(fm_cores(&cores, Int32(cores.count)))
        guard coreCount > 0 else { throw .agent("The processor load could not be read.") }
        var links = [fm_if](repeating: fm_if(), count: 256)
        let linkCount = max(0, Int(fm_interfaces(&links, Int32(links.count))))
        var drives = [fm_io](repeating: fm_io(), count: 64)
        let driveCount = max(0, Int(fm_disk_io(&drives, Int32(drives.count))))
        return Counters(cores: Array(cores.prefix(coreCount)),
                        net: links.prefix(linkCount).map { (Self.string($0.name), Count(incoming: $0.rx, outgoing: $0.tx)) },
                        disks: drives.prefix(driveCount).map { ($0.id, Self.string($0.name), Count(incoming: $0.read, outgoing: $0.write)) })
    }

    private func cpu(from before: Counters, to now: Counters) -> Sample.CPU {
        var cores = [Double](repeating: 0, count: now.cores.count)
        var busy = 0.0, total = 0.0
        if before.cores.count == now.cores.count {
            for index in cores.indices {
                let coreBusy = Double(now.cores[index].busy &- before.cores[index].busy)
                let coreTotal = Double(now.cores[index].total &- before.cores[index].total)
                if coreTotal > 0 { cores[index] = min(100, 100 * coreBusy / coreTotal) }
                busy += coreBusy
                total += coreTotal
            }
        }
        var load = [Double](repeating: 0, count: 3)
        if getloadavg(&load, 3) != 3 { load = [] }
        return Sample.CPU(total: total > 0 ? min(100, 100 * busy / total) : 0, cores: cores, freqMHz: nil, load: load)
    }

    private func memory() throws(AgentProblem) -> Sample.Memory {
        var m = fm_mem()
        guard fm_memory(&m) == 0 else { throw .agent("The memory use could not be read.") }
        let used = min(m.app + m.wired + m.compressed, m.total)
        return Sample.Memory(total: Double(m.total), used: Double(used), available: Double(m.total - used), cached: Double(m.cached),
                             swapTotal: Double(m.swapTotal), swapUsed: Double(m.swapUsed))
    }

    private func net(from before: Counters, to now: Counters, seconds: Double) -> [Sample.Interface] {
        let old = Dictionary(before.net.map { ($0.name, $0.count) }, uniquingKeysWith: { $1 })
        return now.net.filter { !$0.name.hasPrefix("lo") && ($0.count.incoming > 0 || $0.count.outgoing > 0) }.map { link in
            let rate = Self.rate(from: old[link.name], to: link.count, seconds: seconds)
            return Sample.Interface(name: link.name, rx: rate.incoming, tx: rate.outgoing, rxTotal: Double(link.count.incoming),
                                    txTotal: Double(link.count.outgoing), virtual: Self.isVirtual(link.name))
        }
    }

    private func diskIO(from before: Counters, to now: Counters, seconds: Double) -> [Sample.DiskIO] {
        let old = Dictionary(before.disks.map { ($0.id, $0.count) }, uniquingKeysWith: { $1 })
        return now.disks.map { disk in
            let rate = Self.rate(from: old[disk.id], to: disk.count, seconds: seconds)
            return Sample.DiskIO(device: disk.name, read: rate.incoming, write: rate.outgoing)
        }.sorted { $0.device < $1.device }
    }

    private func disks() -> [Sample.Disk] {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return [] }
        var mounts = Array(repeating: statfs(), count: Int(count) + 8)
        let filled = getfsstat(&mounts, Int32(mounts.count * MemoryLayout<statfs>.stride), MNT_NOWAIT)
        var seen: [String: Bool] = [:]
        var disks: [Sample.Disk] = []
        for var mount in mounts.prefix(max(0, Int(filled))) {
            let path = Self.string(mount.f_mntonname), device = Self.string(mount.f_mntfromname)
            guard device.hasPrefix("/dev/"), mount.f_flags & UInt32(MNT_LOCAL) != 0, mount.f_blocks > 0 else { continue }
            if path != "/" {
                guard mount.f_flags & UInt32(MNT_DONTBROWSE) == 0 else { continue }
                let key = "\(device) \(path)"
                let isImage = images[key] ?? (fm_device_is_image(String(device.dropFirst(5))) != 0)
                seen[key] = isImage
                if isImage { continue }
            }
            var fresh = statfs()
            if statfs(path, &fresh) == 0 { mount = fresh }
            let block = Double(mount.f_bsize), total = Double(mount.f_blocks)
            disks.append(Sample.Disk(mount: path, device: device, fs: Self.string(mount.f_fstypename), total: total * block,
                                     used: (total - Double(mount.f_bfree)) * block, free: Double(mount.f_bavail) * block))
        }
        images = seen
        return disks
    }

    private func battery() -> Sample.Battery? {
        var b = fm_batt()
        guard fm_battery(&b) == 0, b.installed != 0, b.percent >= 0 else { return nil }
        let state = b.external == 0 ? "discharging" : b.full != 0 ? "full" : b.charging != 0 ? "charging" : "ac"
        let isMoving = state == "discharging" || state == "charging"
        return Sample.Battery(percent: Double(b.percent), state: state, minutes: isMoving && (1..<65535).contains(b.minutes) ? Double(b.minutes) : nil,
                              watts: b.hasPower != 0 ? Double(b.milliwatts) / 1000 : nil, cycles: b.cycles >= 0 ? Int(b.cycles) : nil,
                              healthPc: b.health10 > 0 ? Double(b.health10) / 10 : nil)
    }

    private func gpus() -> [Sample.GPU] {
        let service = fm_gpu_open()
        guard service != 0 else { return [] }
        defer { IOObjectRelease(service) }
        var name = [CChar](repeating: 0, count: 128)
        var util: Int64 = -1, memory: Int64 = -1
        guard fm_gpu_read(service, &name, Int32(name.count), &util, &memory) != 0 else { return [] }
        let model = Self.string(name)
        return [Sample.GPU(name: model.isEmpty ? "GPU" : "\(model) GPU", util: Double(util), memUsed: memory >= 0 ? Double(memory) : nil, unified: true)]
    }

    private func host() -> Sample.Host {
        let system = ProcessInfo.processInfo
        let version = system.operatingSystemVersion
        let patch = version.patchVersion > 0 ? ".\(version.patchVersion)" : ""
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        let hasBoot = sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0
        let uptime = hasBoot ? Date.now.timeIntervalSince1970 - Double(boot.tv_sec) : system.systemUptime
        return Sample.Host(name: name, os: "darwin", osName: "macOS \(version.majorVersion).\(version.minorVersion)\(patch)",
                           kernel: Self.sysctl("kern.osrelease"), cpuModel: Self.sysctl("machdep.cpu.brand_string"), uptime: uptime, agent: "")
    }

    private static func rate(from old: Count?, to new: Count, seconds: Double) -> (incoming: Double, outgoing: Double) {
        guard let old, seconds > 0 else { return (0, 0) }
        func perSecond(_ a: UInt64, _ b: UInt64) -> Double { b >= a ? (Double(b - a) / seconds).rounded() : 0 }
        return (perSecond(old.incoming, new.incoming), perSecond(old.outgoing, new.outgoing))
    }

    private static func isVirtual(_ name: String) -> Bool {
        let number = name.dropFirst(2)
        return !name.hasPrefix("en") || number.isEmpty || !number.allSatisfy(\.isNumber)
    }

    private static func hostName() -> String {
        var name = [CChar](repeating: 0, count: 256)
        fm_hostname(&name, Int32(name.count))
        let text = string(name)
        return text.isEmpty ? "This Mac" : text
    }

    private static func sysctl(_ key: String) -> String {
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var text = [CChar](repeating: 0, count: size)
        guard sysctlbyname(key, &text, &size, nil, 0) == 0 else { return "" }
        return string(text)
    }

    private static func string<T>(_ value: T) -> String {
        withUnsafeBytes(of: value) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    private static func string(_ value: [CChar]) -> String {
        String(decoding: value.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
}
