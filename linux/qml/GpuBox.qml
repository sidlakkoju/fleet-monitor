import QtQuick
import Fleety.Core

Box {
    id: box

    property var gpu
    property alias series: graph.series

    title: "gpu"
    note: gpu.name
    accent: Theme.gpu

    MeterRow { label: "util"; spoken: "GPU utilisation"; percent: box.gpu.util; detail: box.gpu.clockMHz === undefined ? "" : Units.frequency(box.gpu.clockMHz).padStart(8) }
    LoadGraph { id: graph }
    MeterRow {
        visible: !!box.gpu.memTotal
        label: "vram"
        spoken: "VRAM"
        percent: box.gpu.memTotal ? (box.gpu.memUsed ?? 0) / box.gpu.memTotal * 100 : 0
        detail: (Units.bytes(box.gpu.memUsed ?? 0).trim() + " of " + Units.bytes(box.gpu.memTotal ?? 0).trim()).padStart(20)
    }
    FactGrid {
        visible: facts.length > 0
        facts: {
            const g = box.gpu, list = []
            if (g.memUsed !== undefined && !g.memTotal) list.push({ name: g.unified ? "shared mem" : "memory", value: Units.bytes(g.memUsed).trim() })
            if (g.tempC !== undefined) list.push({ name: "temp", value: Units.celsius(g.tempC).trim(), color: Colors.ramp((g.tempC - 40) / 50) })
            if (g.watts !== undefined) list.push({ name: "power", value: Units.watts(g.watts).trim() })
            if (g.wattsLimit !== undefined) list.push({ name: "limit", value: Units.watts(g.wattsLimit).trim() })
            if (g.fanPc !== undefined) list.push({ name: "fan", value: Units.percent(g.fanPc).trim() })
            return list
        }
    }
}
