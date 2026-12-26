import QtQuick
import QtQuick.Controls
import Fleety.Core

Column {
    width: Math.min(parent.width, 340)
    anchors.horizontalCenter: parent.horizontalCenter
    spacing: 14
    topPadding: 100

    Glyph { name: "office-chart-bar-symbolic"; size: 48; color: Theme.good; anchors.horizontalCenter: parent.horizontalCenter }
    Prose { text: "No machines yet"; color: Theme.text; font { pixelSize: 20; weight: Font.DemiBold } anchors.horizontalCenter: parent.horizontalCenter }
    Prose { width: parent.width; horizontalAlignment: Text.AlignHCenter; text: "Run this on a machine in your tailnet, then copy the line it prints." }
    CommandText { anchors.horizontalCenter: parent.horizontalCenter }
    Button { width: parent.width; text: "Paste setup code"; icon.name: "edit-paste"; onClicked: Fleet.showSheet("paste") }
    Button { width: parent.width; text: "Add by hand"; onClicked: Fleet.showSheet("add") }
}
