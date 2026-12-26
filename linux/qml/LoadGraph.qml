import QtQuick
import Fleety.Core

DotGraph {
    ceiling: 100
    width: parent ? parent.width : 0
    height: Math.round(84 * Theme.scale)

    Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        height: 1
        color: Theme.unlit
        z: -1
    }
}
