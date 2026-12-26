import QtQuick
import Fleety.Core

Column {
    id: list

    property int tick
    readonly property var rows: { tick; Fleet.aiRevision; return Fleet.aiRows() }

    width: parent ? parent.width : 0
    spacing: 10

    Timer { running: list.visible; interval: 30000; repeat: true; onTriggered: ++list.tick }
    Repeater {
        model: list.rows.length

        MeterRow {
            readonly property var row: list.rows[index] ?? { label: "", percent: 0, number: "", color: "transparent", detail: "", isStale: false }

            label: row.label
            percent: row.percent
            number: row.number
            accent: row.color
            detail: row.detail
            spoken: row.label.trim() + " limit left, time to reset"
            opacity: row.isStale ? 0.5 : 1
        }
    }
}
