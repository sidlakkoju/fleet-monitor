import QtQuick
import Fleety.Core

Column {
    id: table

    property var titles
    property var rows: []

    width: parent ? parent.width : 0
    spacing: 8

    component Cells: Item {
        property string name
        property string first
        property string second
        property color tint: Theme.text

        width: table.width
        height: b.implicitHeight

        Mono { value: parent.name; color: parent.tint; elide: Text.ElideMiddle; anchors { left: parent.left; right: a.left; rightMargin: 8 } }
        Mono { id: a; value: parent.first; color: parent.tint; anchors { right: b.left; rightMargin: 8 } }
        Mono { id: b; value: parent.second; color: parent.tint; anchors.right: parent.right }
    }

    Cells { first: table.titles[0].padStart(4).padEnd(10); second: table.titles[1].padStart(4).padEnd(10); tint: Theme.dim }
    Repeater {
        model: table.rows.length

        Column {
            readonly property var row: table.rows[index] ?? { name: "", first: 0, second: 0 }

            spacing: 1

            Cells { name: row.name; first: Units.rate(row.first); second: Units.rate(row.second); tint: row.isDim ? Theme.dim : Theme.text }
            Mono { visible: !!row.note; value: row.note ?? ""; isSmall: true; color: Theme.dim; width: table.width }
        }
    }
}
