import QtQuick
import QtQuick.Controls
import org.kde.kirigami as Kirigami
import Fleety.Core

Dialog {
    id: sheet

    default property alias content: inner.data
    property bool isLocked: false

    parent: Overlay.overlay
    anchors.centerIn: parent
    width: Math.min(460, parent ? parent.width - 40 : 460)
    modal: true
    padding: 20
    closePolicy: isLocked ? Popup.NoAutoClose : Popup.CloseOnEscape
    Component.onCompleted: open()
    onRejected: Fleet.closeSheet()

    Kirigami.Theme.inherit: false
    Kirigami.Theme.colorSet: Kirigami.Theme.Window

    contentItem: Column {
        id: inner
        spacing: 12
    }
}
