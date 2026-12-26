import QtQuick

Rectangle {
    id: banner

    property string icon: "dialog-warning-symbolic"
    property string text
    property int column: -1

    width: parent ? parent.width : 0
    implicitHeight: label.implicitHeight + 24
    radius: 12
    color: Theme.fade(Theme.caution, 0.14)

    Glyph { id: sign; name: banner.icon; x: 12; y: 12 }
    Prose {
        id: label
        text: banner.text
        color: Theme.text
        y: 12
        anchors { left: sign.right; leftMargin: 8; right: parent.right; rightMargin: 12 }
    }
}
