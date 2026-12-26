import QtQuick
import Fleety.Core

Box {
    id: box

    property var temps: []
    property var fans: []

    title: "sensors"
    accent: Theme.sensors

    Repeater {
        model: box.temps.length

        Item {
            readonly property var temp: box.temps[index] ?? { label: "", c: 0 }

            width: parent.width
            height: label.implicitHeight

            Mono { id: label; value: temp.label; elide: Text.ElideMiddle; anchors { left: parent.left; right: meter.left; rightMargin: 8 } }
            BlockMeter { id: meter; width: 82; height: 9; percent: temp.c; anchors { right: degrees.left; rightMargin: 8; verticalCenter: parent.verticalCenter } }
            Mono { id: degrees; value: Units.celsius(temp.c); anchors.right: parent.right }
        }
    }
    Rectangle { visible: box.temps.length > 0 && box.fans.length > 0; width: parent.width; height: 1; color: Theme.unlit }
    Repeater {
        model: box.fans.length

        Item {
            readonly property var fan: box.fans[index] ?? { label: "", rpm: 0 }

            width: parent.width
            height: rpm.implicitHeight

            Mono { value: fan.label; anchors { left: parent.left; right: rpm.left; rightMargin: 8 } }
            Mono { id: rpm; value: Units.fixed(fan.rpm, 0).padStart(5) + " rpm"; anchors.right: parent.right }
        }
    }
}
