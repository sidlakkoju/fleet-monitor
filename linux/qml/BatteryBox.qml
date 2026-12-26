import QtQuick
import Fleety.Core

Box {
    id: box

    property var battery

    title: "battery"
    note: Words.batteryState(battery.state)
    accent: Theme.battery

    MeterRow { label: "now"; spoken: "Battery"; percent: box.battery.percent; accent: Theme.batteryColor(box.battery) }
    FactGrid {
        visible: facts.length > 0
        facts: {
            const b = box.battery, list = []
            if (b.minutes !== undefined) list.push({ name: b.state === "discharging" ? "time left" : "until full", value: Units.duration(b.minutes * 60) })
            if (b.watts !== undefined && Math.abs(b.watts) >= 0.05) list.push({ name: b.watts < 0 ? "charging at" : "power", value: Units.watts(Math.abs(b.watts)).trim() })
            if (b.healthPc !== undefined) list.push({ name: "health", value: Units.percent(b.healthPc).trim() })
            if (b.cycles !== undefined) list.push({ name: "cycles", value: String(b.cycles) })
            return list
        }
    }
}
