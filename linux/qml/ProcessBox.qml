import QtQuick
import QtQuick.Controls
import Fleety.Core

Box {
    id: box

    property var machine
    property int total
    property bool showsAll: false
    readonly property int shortCount: 20
    readonly property var rows: { machine.revision; return machine.processes(filter.text) }

    title: "proc"
    note: total + " processes"
    accent: Theme.processes

    component SortButton: AbstractButton {
        id: button

        property string key
        readonly property bool isOn: box.machine.processKey === key

        text: key === "cpu" ? "cpu" : "mem"
        implicitWidth: Math.round(48 * Theme.scale)
        implicitHeight: Theme.target
        Accessible.name: key === "cpu" ? "Sort by CPU" : "Sort by memory"
        onClicked: box.machine.processKey = key

        contentItem: Item {}
        background: Rectangle {
            radius: 8
            color: button.isOn ? Theme.processes : Theme.unlit
            border { width: button.visualFocus ? 1 : 0; color: Theme.accent }

            Mono { anchors.centerIn: parent; value: button.text; isBold: button.isOn; color: button.isOn ? "black" : Theme.text }
        }
    }

    Row {
        width: parent.width
        spacing: 8

        Rectangle {
            width: parent.width - 2 * (Math.round(48 * Theme.scale) + 8)
            height: Theme.target
            radius: 8
            color: Theme.unlit

            Glyph { id: lens; name: "search-symbolic"; color: Theme.dim; x: 10; anchors.verticalCenter: parent.verticalCenter }
            TextInput {
                id: filter
                anchors { left: lens.right; leftMargin: 6; right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                clip: true
                color: Theme.text
                selectionColor: Theme.selection
                selectByMouse: true
                activeFocusOnTab: true
                font { family: Theme.mono; pixelSize: Theme.figure }
                Accessible.name: "Filter by name"
                Keys.onEscapePressed: text = ""

                Mono { visible: !filter.text; value: "Filter by name"; color: Theme.dim }
            }
        }
        SortButton { key: "cpu" }
        SortButton { key: "memory" }
    }
    Prose { visible: box.rows.length === 0; text: filter.text ? "No match among the busiest processes." : "No processes reported." }
    Column {
        width: parent.width
        spacing: 7

        Repeater {
            model: box.showsAll ? box.rows.length : Math.min(box.rows.length, box.shortCount)

            Item {
                readonly property var process: box.rows[index] ?? { pid: 0, name: "", user: "", cpu: 0, mem: 0 }

                width: parent.width
                height: name.implicitHeight

                Mono { id: name; value: process.name; width: Math.min(implicitWidth, cpu.x - 60) }
                Mono {
                    value: process.pid + " " + process.user
                    isSmall: true
                    color: Theme.dim
                    anchors { left: name.right; leftMargin: 14; right: cpu.left; rightMargin: 6; baseline: name.baseline }
                }
                Mono {
                    id: cpu
                    value: Units.processCPU(process.cpu) + "%"
                    color: process.cpu >= 1 ? Colors.ramp(process.cpu / 200) : Theme.dim
                    anchors { right: mem.left; rightMargin: 8 }
                }
                Mono { id: mem; value: Units.bytes(process.mem); color: box.machine.processKey === "memory" ? Theme.text : Theme.dim; anchors.right: parent.right }
            }
        }
    }
    LinkText {
        visible: box.rows.length > box.shortCount
        width: parent.width
        text: box.showsAll ? "Show fewer" : "Show all " + box.rows.length
        onClicked: box.showsAll = !box.showsAll
    }
}
