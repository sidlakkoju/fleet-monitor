import QtQuick
import Fleety.Core

Item {
    id: row

    property string label
    property real percent
    property string detail
    property string spoken: label
    property string number: Units.percent(percent)
    property alias accent: meter.accent

    width: parent ? parent.width : implicitWidth
    implicitHeight: name.implicitHeight
    Accessible.role: Accessible.ProgressBar
    Accessible.name: spoken + ", " + amount.value.trim() + (detail ? ", " + detail.trim() : "")

    Mono {
        id: name
        value: row.label.padEnd(4)
        color: Theme.dim
    }
    BlockMeter {
        id: meter
        percent: row.percent
        height: 9
        anchors { left: name.right; leftMargin: 8; right: amount.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
    }
    Mono {
        id: amount
        value: row.number
        anchors { right: extra.left; rightMargin: row.detail ? 8 : 0 }
    }
    Mono {
        id: extra
        value: row.detail
        color: Theme.dim
        isSmall: true
        anchors { right: parent.right; baseline: amount.baseline }
    }
}
