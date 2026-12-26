import QtQuick

Item {
    id: box

    property string title
    property string note
    property color accent: Theme.dim
    property int column: -1
    default property alias content: inner.data
    readonly property int tagHeight: Math.round(20 * Theme.scale)

    implicitHeight: inner.implicitHeight + tagHeight + 20
    implicitWidth: 340

    Rectangle {
        anchors { fill: parent; topMargin: box.tagHeight / 2 - 1 }
        color: "transparent"
        radius: 12
        border { width: 1; color: Theme.fade(box.accent, 0.45) }
    }

    component Tag: Rectangle {
        property alias label: label

        color: Theme.background
        height: box.tagHeight
        width: Math.min(label.implicitWidth, label.width) + 12

        Mono {
            id: label
            anchors.verticalCenter: parent.verticalCenter
            x: 6
        }
    }

    Tag {
        id: tag
        x: 14
        label { value: box.title; color: box.accent; isBold: true; font.pixelSize: Theme.title; width: Math.min(label.implicitWidth, box.width - 50) }
    }

    Tag {
        visible: box.note !== "" && label.width > 20
        x: box.width - width - 14
        label {
            value: box.note; color: Theme.dim; isSmall: true
            width: Math.min(label.implicitWidth, box.width - tag.width - 64)
        }
    }

    Column {
        id: inner
        spacing: 10
        x: 14
        y: box.tagHeight + 6
        width: box.width - 28
    }
}
