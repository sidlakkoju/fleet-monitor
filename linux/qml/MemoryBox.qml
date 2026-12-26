import QtQuick
import Fleety.Core

Box {
    id: box

    property var mem
    property alias series: graph.series

    title: "mem"
    note: Units.bytes(mem.total).trim()
    accent: Theme.memory

    MeterRow { label: "used"; spoken: "Memory used"; percent: box.mem.usedPercent; detail: Units.bytes(box.mem.used) }
    LoadGraph { id: graph }
    FactGrid { facts: [{ name: "available", value: Units.bytes(box.mem.available).trim() }, { name: "cached", value: Units.bytes(box.mem.cached).trim() }] }
    MeterRow {
        visible: box.mem.swapTotal > 0
        label: "swap"
        percent: box.mem.swapPercent
        detail: (Units.bytes(box.mem.swapUsed).trim() + " of " + Units.bytes(box.mem.swapTotal).trim()).padStart(20)
    }
    Mono { visible: box.mem.swapTotal === 0; value: "no swap"; isSmall: true; color: Theme.dim }
}
