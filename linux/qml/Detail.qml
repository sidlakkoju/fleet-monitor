import QtQuick
import QtQuick.Controls
import Fleety.Core

Scroller {
    id: page

    property var machine
    property var sample: ({})
    readonly property var live: machine?.live ?? ({})
    readonly property bool isReady: !!machine && machine.hasSample
    readonly property bool isEarly: !machine?.hasLive && !machine?.hasProblem && !machine?.isStale

    function series(track) { machine?.revision; return machine ? machine.series(track) : undefined }

    Binding on sample { when: page.isReady; value: page.machine?.sample; restoreMode: Binding.RestoreNone }

    Rectangle {
        visible: !!page.machine && (page.machine.hasProblem || page.machine.isStale)
        width: parent.width
        height: note.implicitHeight + 24
        radius: 12
        color: Theme.fade(Theme.critical, page.machine?.hasProblem ? 0.12 : 0.05)

        ProblemNote { id: note; machine: page.machine ?? ({}); x: 12; y: 12; width: parent.width - 24 }
    }
    BusyIndicator {
        visible: !page.isReady && !page.machine?.hasProblem
        anchors.horizontalCenter: parent.horizontalCenter
    }
    Column {
        visible: page.isReady
        x: 4
        spacing: 2

        Mono { isSmall: true; value: page.isReady ? page.sample.host.osName + " · up " + Units.duration(page.sample.host.uptime) : "" }
        Mono {
            isSmall: true
            color: Theme.dim
            value: page.isReady ? "kernel " + page.sample.host.kernel + (page.sample.host.agent ? " · agent " + page.sample.host.agent : "") : ""
        }
    }
    WarningList { warnings: page.sample.warnings ?? [] }
    Loader {
        width: parent.width
        active: page.isReady
        opacity: page.machine?.isStale ? 0.5 : 1
        sourceComponent: PanelColumns {
            id: columns

            CpuBox { column: 0; cpu: page.sample.cpu; model: page.sample.host.cpuModel ?? ""; series: page.series("cpu") }
            Repeater {
                model: page.isEarly ? 0 : (page.live.gpus ?? []).length

                GpuBox { required property int index; column: 1; gpu: page.live.gpus[index] ?? ({ name: "", util: 0 }); series: page.series("gpu" + index) }
            }
            EnergyBox { column: 1; visible: !page.isEarly && !!page.sample.energy; energy: page.sample.energy ?? ({ watts: 0, todayWh: 0 }); series: page.series("watts") }
            MemoryBox { column: 0; visible: !page.isEarly; mem: page.sample.mem; series: page.series("memory") }
            DiskBox { column: 1; visible: !page.isEarly && page.sample.disks.length + page.sample.diskIO.length > 0; page: page }
            NetworkBox { column: 1; visible: !page.isEarly && page.sample.net.length > 0; page: page }
            SensorBox {
                column: 1
                temps: page.live.temps ?? []
                fans: page.live.fans ?? []
                visible: !page.isEarly && temps.length + fans.length > 0
            }
            BatteryBox { column: 1; visible: !page.isEarly && !!page.sample.battery; battery: page.sample.battery ?? ({ percent: 0, state: "" }) }
            LoadBox { column: 0; visible: !page.isEarly }
            ProcessBox { column: 0; visible: !page.isEarly && !!page.live.procs; machine: page.machine; total: page.live.procs?.total ?? 0 }
        }
    }
}
