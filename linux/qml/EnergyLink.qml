import QtQuick
import QtQuick.Controls

AbstractButton {
    id: link

    property string title
    property string detail
    property int column: -1

    implicitHeight: name.implicitHeight + 28
    HoverHandler { cursorShape: Qt.PointingHandCursor }

    contentItem: Item {}
    background: Rectangle {
        radius: 12
        color: link.hovered ? Qt.rgba(1, 1, 1, 0.03) : "transparent"
        border { width: 1; color: Theme.fade(Theme.battery, link.visualFocus ? 1 : 0.45) }

        Drawing { id: sign; path: bolt; color: Theme.battery; x: 14; anchors.verticalCenter: parent.verticalCenter }
        Mono { id: name; value: link.title; isBold: true; font.pixelSize: Theme.title; anchors { left: sign.right; leftMargin: 10; verticalCenter: parent.verticalCenter } }
        Mono {
            value: link.detail
            isSmall: true
            color: Theme.dim
            horizontalAlignment: Text.AlignRight
            anchors { left: name.right; leftMargin: 8; right: arrow.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
        }
        Glyph { id: arrow; name: "go-next-symbolic"; size: Theme.small; color: Theme.dim; anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter } }
    }
}
