import QtQuick

TextEdit {
    property string command: "~/.local/bin/fleet-agent -pair-code"

    text: command
    readOnly: true
    selectByMouse: true
    color: Theme.text
    selectionColor: Theme.selection
    font { family: Theme.mono; pixelSize: Theme.figure }
}
