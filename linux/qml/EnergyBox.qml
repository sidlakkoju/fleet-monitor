import QtQuick
import QtQuick.Controls
import Fleety.Core

Box {
    id: box

    property var energy
    property var series

    title: "energy"
    note: "watts, last 2 minutes"
    accent: Theme.battery

    function ceilingFor(peak) {
        let top = 15
        while (top < peak) top *= 2
        return top
    }

    DotGraph {
        width: parent.width
        height: Math.round(60 * Theme.scale)
        series: box.series
        ceiling: box.ceilingFor(box.series.peak)
        usesRamp: false
        accent: Theme.battery
    }
    FactGrid {
        facts: [
            { name: "now", value: Units.watts(box.energy.watts).trim() },
            { name: "today", value: Units.energy(box.energy.todayWh) },
            { name: "cost today", value: Units.money(box.energy.todayWh / 1000 * Settings.price) }
        ]
    }
    LinkText { width: parent.width; text: "Open Energy"; onClicked: Fleet.showsEnergy = true }
}
