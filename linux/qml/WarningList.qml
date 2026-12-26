import QtQuick

Column {
    id: list

    property var warnings: []

    width: parent ? parent.width : 0
    spacing: 5
    visible: warnings.length > 0

    Repeater {
        model: list.warnings.length

        Rectangle {
            readonly property var warning: list.warnings[index] ?? { isCritical: false, text: "" }

            width: list.width
            height: text.implicitHeight + 10
            radius: 8
            color: Theme.fade(Theme.level(warning), 0.14)

            Glyph {
                id: sign
                name: warning.isCritical ? "dialog-warning-symbolic" : "dialog-warning-symbolic"
                color: Theme.level(warning)
                x: 10
                anchors.verticalCenter: parent.verticalCenter
            }
            Prose {
                id: text
                text: warning.text
                color: Theme.text
                font.weight: Font.Medium
                anchors { left: sign.right; leftMargin: 8; right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
            }
        }
    }
}
