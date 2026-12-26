import QtQuick
import QtQuick.Controls

AbstractButton {
    id: link

    implicitHeight: Theme.target
    implicitWidth: label.implicitWidth + 16
    HoverHandler { cursorShape: Qt.PointingHandCursor }

    contentItem: Item {}
    background: Prose {
        id: label
        text: link.text
        color: Theme.accent
        font { weight: Font.Medium; underline: link.hovered || link.visualFocus }
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
    }
}
