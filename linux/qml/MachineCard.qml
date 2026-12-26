import QtQuick
import QtQuick.Controls
import Fleety.Core

AbstractButton {
    id: card

    property var machine
    readonly property var sample: machine.sample

    implicitHeight: box.implicitHeight
    opacity: pressed ? 0.6 : 1
    hoverEnabled: true
    onClicked: Fleet.go(machine.id)
    Accessible.name: machine.name + ", " + machine.statusText
    HoverHandler { cursorShape: Qt.PointingHandCursor }

    contentItem: Item {}
    background: Box {
        id: box
        width: card.width
        title: card.machine.name
        accent: card.machine.hasProblem ? Theme.critical : card.machine.isOnline ? Theme.cpu : Theme.dim

        Item {
            width: parent.width
            height: status.implicitHeight

            StatusDot { id: dot; machine: card.machine; anchors.verticalCenter: parent.verticalCenter }
            Mono { id: status; value: card.machine.statusText; isSmall: true; anchors { left: dot.right; leftMargin: 6 } }
            Mono {
                value: card.machine.hasSample ? card.sample.host.osName + " · up " + Units.duration(card.sample.host.uptime) : card.machine.address
                color: Theme.dim
                isSmall: true
                horizontalAlignment: Text.AlignRight
                anchors { left: status.right; leftMargin: 8; right: chevron.left; rightMargin: 6 }
            }
            Glyph { id: chevron; name: "go-next-symbolic"; size: Theme.small; color: Theme.dim; anchors { right: parent.right; verticalCenter: parent.verticalCenter } }
        }
        ProblemNote { machine: card.machine }
        Loader {
            width: parent.width
            active: card.machine.hasSample
            visible: active
            opacity: card.machine.isStale ? 0.5 : 1
            sourceComponent: Column {
                spacing: 10

                WarningList { warnings: card.sample.warnings }
                DotGraph {
                    width: parent.width
                    height: 30
                    series: { card.machine.revision; return card.machine.series("cpu") }
                }
                MeterRow {
                    label: "cpu"; spoken: "CPU"
                    percent: card.sample.cpu.total
                    detail: ("load " + Units.load(card.sample.cpu.load[0] ?? 0).trim()).padStart(14)
                }
                MeterRow {
                    label: "mem"; spoken: "Memory"
                    percent: card.sample.mem.usedPercent
                    detail: (Units.bytes(card.sample.mem.available).trim() + " avail").padStart(14)
                }
                MeterRow {
                    readonly property var disk: card.sample.mainDisk

                    visible: !!disk
                    label: "disk"; spoken: "Disk"
                    percent: disk?.usedPercent ?? 0
                    detail: (Units.bytes(disk?.free ?? 0).trim() + " free").padStart(14)
                }
                MeterRow {
                    readonly property var battery: card.sample.battery

                    visible: !!battery
                    label: "batt"; spoken: "Battery"
                    percent: battery?.percent ?? 0
                    accent: battery ? Theme.batteryColor(battery) : "transparent"
                    detail: Words.batteryState(battery?.state ?? "").padStart(14)
                }
                Row {
                    spacing: 8

                    Mono { value: "net "; color: Theme.dim }
                    Mono { value: "↓"; color: Theme.network; isBold: true }
                    Mono { value: Units.rate(card.sample.netDown) }
                    Mono { value: "↑"; color: Theme.upload; isBold: true }
                    Mono { value: Units.rate(card.sample.netUp) }
                }
                Item {
                    readonly property var energy: card.sample.energy

                    visible: !!energy
                    width: parent.width
                    height: label.implicitHeight

                    Mono { id: label; value: "power"; color: Theme.dim }
                    Mono { value: parent.energy ? Units.watts(parent.energy.watts).trim() : ""; color: Theme.battery; anchors { left: label.right; leftMargin: 8 } }
                    Mono { value: "today"; color: Theme.dim; anchors { right: today.left; rightMargin: 6 } }
                    Mono {
                        id: today
                        value: parent.energy ? Units.energy(parent.energy.todayWh) + " · " + Units.money(parent.energy.todayWh / 1000 * Settings.price) : ""
                        anchors.right: parent.right
                    }
                }
            }
        }
    }
}
