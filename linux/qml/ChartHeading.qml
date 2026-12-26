import QtQuick

Item {
    property alias title: title.value
    property alias note: note.value

    width: parent ? parent.width : 0
    implicitHeight: title.implicitHeight

    Mono { id: title; isBold: true; width: Math.min(implicitWidth, parent.width - (note.value ? note.width + 8 : 0)) }
    Mono { id: note; isSmall: true; color: Theme.dim; anchors { right: parent.right; baseline: title.baseline } }
}
