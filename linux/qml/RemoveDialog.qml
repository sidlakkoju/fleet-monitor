import QtQuick
import QtQuick.Controls
import Fleety.Core

Dialog {
    id: dialog

    property string machineID
    property string name

    parent: Overlay.overlay
    anchors.centerIn: parent
    modal: true
    padding: 20
    title: "Remove " + name + "?"
    onAccepted: Fleet.remove(machineID)

    contentItem: Prose { color: Theme.text; text: "Its address and token are removed from this computer." }
    footer: DialogButtonBox {
        Button { text: "Cancel"; DialogButtonBox.buttonRole: DialogButtonBox.RejectRole }
        Button { text: "Remove"; icon.name: "edit-delete"; DialogButtonBox.buttonRole: DialogButtonBox.AcceptRole }
    }
}
