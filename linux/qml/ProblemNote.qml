import QtQuick
import Fleety.Core

Column {
    id: note

    property var machine
    property real now: Date.now() / 1000

    width: parent ? parent.width : 0
    spacing: 3
    visible: machine.hasProblem || machine.isStale

    Timer {
        running: note.visible
        interval: 10000
        repeat: true
        triggeredOnStart: true
        onTriggered: note.now = Date.now() / 1000
    }
    Prose {
        width: parent.width
        font.weight: Font.DemiBold
        color: note.machine.hasProblem ? Theme.critical : Theme.dim
        text: (note.machine.problemTitle || "Updating")
              + (note.machine.hasSample ? " · values from " + Units.ago(Math.max(0, note.now - note.machine.receivedAt)) : "")
    }
    Prose {
        width: parent.width
        visible: text !== ""
        color: Theme.text
        text: note.machine.problemText
    }
}
