import QtQuick

Grid {
    id: grid

    property var facts: []
    property real minimum: 82
    readonly property int count: Math.max(1, Math.floor((width + 8) / (minimum * Theme.scale + 8)))

    width: parent ? parent.width : 0
    columns: count
    columnSpacing: 8
    rowSpacing: 8

    Repeater {
        model: grid.facts.length

        Column {
            readonly property var fact: grid.facts[index] ?? { name: "", value: "" }

            width: Math.floor((grid.width + 8) / grid.count) - 8
            spacing: 1

            Mono { value: fact.name; color: Theme.dim; isSmall: true; width: parent.width }
            Mono { value: fact.value; color: fact.color ?? Theme.text; isBold: true; width: parent.width }
        }
    }
}
