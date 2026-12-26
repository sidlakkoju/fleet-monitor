import QtQuick
import Fleety.Core

Column {
    id: flow

    property var up
    property var down

    width: parent ? parent.width : 0
    spacing: 2

    component Lane: Item {
        property var lane

        width: flow.width
        implicitHeight: now.implicitHeight

        Mono { id: arrow; value: lane.arrow; color: lane.color; isBold: true }
        Mono { id: name; value: lane.name; color: Theme.dim; anchors { left: arrow.right; leftMargin: 6 } }
        Mono { id: now; value: Units.rate(lane.series.latest); anchors { left: name.right; leftMargin: 6 } }
        Mono {
            value: "peak " + Units.rate(lane.series.peak)
            color: Theme.dim
            isSmall: true
            anchors { right: parent.right; baseline: now.baseline }
            visible: now.x + now.width + width < parent.width
        }
    }
    component Graph: DotGraph {
        property var lane

        width: flow.width
        height: Math.round(40 * Theme.scale)
        series: lane.series
        ceiling: ceilingFor(lane.series.peak)
        usesRamp: false
        accent: lane.color
    }

    Lane { lane: flow.up }
    Graph { lane: flow.up }
    Rectangle { width: flow.width; height: 1; color: Theme.unlit }
    Graph { lane: flow.down; hangsDown: true }
    Lane { lane: flow.down }
}
