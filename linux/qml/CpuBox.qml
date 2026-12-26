import QtQuick
import Fleety.Core

Box {
    id: box

    property var cpu
    property string model
    property alias series: graph.series
    readonly property int count: cpu.cores.length
    readonly property real cell: 138 * Theme.scale * (count > 32 ? 0.55 : 1)

    title: "cpu"
    note: model
    accent: Theme.cpu

    MeterRow { label: "all"; spoken: "CPU, all cores"; percent: box.cpu.total; detail: box.count + " cores" }
    LoadGraph { id: graph }
    FactGrid {
        facts: {
            const list = box.cpu.load.map((load, i) => ({ name: "load " + ["1m", "5m", "15m"][i], value: Units.load(load).trim() }))
            if (box.cpu.freqMHz) list.push({ name: "frequency", value: Units.frequency(box.cpu.freqMHz) })
            return list
        }
    }
    Grid {
        id: grid

        width: parent.width
        columns: Math.max(1, Math.floor((width + 14) / (box.cell + 14)))
        columnSpacing: 14
        rowSpacing: 5

        Repeater {
            model: box.count

            Item {
                width: (grid.width + 14) / grid.columns - 14
                height: number.implicitHeight

                Mono { id: number; isSmall: true; color: Theme.dim; value: String(index).padStart(box.count > 100 ? 3 : 2) }
                BlockMeter {
                    height: 8
                    percent: box.cpu.cores[index] ?? 0
                    anchors { left: number.right; leftMargin: 6; right: share.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
                }
                Mono { id: share; isSmall: true; value: Units.percent(box.cpu.cores[index] ?? 0); anchors.right: parent.right }
            }
        }
    }
}
