import QtQuick

Rectangle {
    property var machine

    width: 8
    height: 8
    radius: 4
    color: machine.isOnline ? Theme.good : machine.hasProblem ? Theme.critical : Theme.dim
}
