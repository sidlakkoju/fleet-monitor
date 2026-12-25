import Foundation
import Testing
@testable import FleetMonitor

struct UnitsTests {
    @Test(arguments: [
        (0.0, "   0 B  "), (512, " 512 B  "), (1023, "1.00 KiB"), (1536, "1.50 KiB"), (999.4 * 1024, " 999 KiB"),
        (999.6 * 1024, "0.98 MiB"), (12.34 * 1_073_741_824, "12.3 GiB"), (931 * 1_073_741_824, " 931 GiB"), (Double.nan, "   0 B  "),
    ] as [(Double, String)])
    func bytes(value: Double, text: String) { #expect(Units.bytes(value) == text) }

    @Test func widthsNeverChange() {
        var value = 1.0
        while value < 1e15 {
            #expect(Units.bytes(value).count == 8)
            #expect(Units.rate(value).count == 10)
            value *= 1.7
        }
        for percent in stride(from: 0.0, through: 100, by: 0.7) { #expect(Units.percent(percent).count == 4) }
        for cpu in [0.0, 9.96, 99.96, 143.2, 999.96, 2400] { #expect(Units.processCPU(cpu).count == 5) }
        for load in [0.0, 9.999, 99.99, 100.2] { #expect(Units.load(load).count == 5) }
    }

    @Test(arguments: [(59.0, "0m"), (3600, "1h 0m"), (90_061, "1d 1h"), (-4, "0m")] as [(Double, String)])
    func duration(seconds: Double, text: String) { #expect(Units.duration(seconds) == text) }

    @Test func others() {
        #expect(Units.frequency(4200) == "4.20 GHz")
        #expect(Units.frequency(800) == "800 MHz")
        #expect(Units.watts(86) == "86.0 W")
        #expect(Units.watts(312.4) == " 312 W")
        #expect(Units.celsius(64) == " 64°C")
        #expect(Units.ago(12) == "12s ago")
        #expect(Units.ago(130) == "2m ago")
    }
}

struct TimeSeriesTests {
    private func series(_ points: [(Double, Double)]) -> TimeSeries {
        var series = TimeSeries()
        for (time, value) in points { series.append(value, at: Date(timeIntervalSince1970: time)) }
        return series
    }

    @Test func latestIsRightmostAndShortGapsAreHeld() {
        let columns = series([(1000, 1), (1003, 2), (1004, 3)]).columns(120)
        #expect(columns.suffix(6) == [nil, 1, 1, 1, 2, 3])
    }

    @Test func longGapsStayEmpty() {
        let columns = series([(1000, 1), (1010, 2)]).columns(120)
        #expect(columns[109] == 1)
        #expect(columns[110..<119].allSatisfy { $0 == nil })
        #expect(columns[119] == 2)
    }

    @Test func dropsOldPointsAndDuplicates() {
        var long = series((0..<400).map { (Double($0), Double($0)) })
        #expect(long.points.count <= 126)
        #expect(!long.columns(120).contains(nil))
        let count = long.points.count
        long.append(5, at: Date(timeIntervalSince1970: 399))
        #expect(long.points.count == count)
        long.append(5, at: Date(timeIntervalSince1970: 100))
        #expect(long.points.count == 1)
    }

    @Test func emptySeries() { #expect(TimeSeries().columns(3) == [nil, nil, nil]) }
}

struct ProcessOrderTests {
    private func process(_ pid: Int, cpu: Double, mem: Double = 0, name: String = "p") -> Sample.Process {
        Sample.Process(pid: pid, name: name, user: "u", cpu: cpu, mem: mem)
    }

    @Test func orderHoldsBetweenSortsWhileValuesChange() {
        var order = ProcessOrder()
        order.update([process(1, cpu: 50), process(2, cpu: 40)], by: .cpu, at: 0)
        order.update([process(1, cpu: 0), process(2, cpu: 90), process(3, cpu: 99)], by: .cpu, at: 1)
        #expect(order.rows.map(\.pid) == [1, 2, 3])
        #expect(order.rows.map(\.cpu) == [0, 90, 99])
        order.update([process(1, cpu: 0), process(2, cpu: 90), process(3, cpu: 99)], by: .cpu, at: 3)
        #expect(order.rows.map(\.pid) == [3, 2, 1])
    }

    @Test func keyChangeSortsAtOnceAndExitedProcessesLeave() {
        var order = ProcessOrder()
        order.update([process(1, cpu: 50, mem: 1), process(2, cpu: 40, mem: 9)], by: .cpu, at: 0)
        order.update([process(1, cpu: 50, mem: 1), process(2, cpu: 40, mem: 9)], by: .memory, at: 0.5)
        #expect(order.rows.map(\.pid) == [2, 1])
        order.update([process(1, cpu: 50, mem: 1)], by: .memory, at: 1)
        #expect(order.rows.map(\.pid) == [1])
    }

    @Test func filter() {
        var order = ProcessOrder()
        order.update([process(1, cpu: 2, name: "WindowServer"), process(2, cpu: 1, name: "node")], by: .cpu, at: 0)
        #expect(order.filtered(" window ").map(\.pid) == [1])
        #expect(order.filtered("").count == 2)
    }
}
