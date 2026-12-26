import QtQuick
import QtQuick.Controls

Rectangle {
    id: segments

    property var options: []
    property string current
    signal picked(string value)

    implicitWidth: options.length * Math.round(100 * Theme.scale) + 6
    implicitHeight: Theme.target + 6
    radius: height / 2
    color: Theme.unlit

    Row {
        anchors { fill: parent; margins: 3 }

        Repeater {
            model: segments.options

            AbstractButton {
                id: option

                required property var modelData
                readonly property bool isOn: segments.current === modelData.value

                width: (segments.width - 6) / segments.options.length
                height: parent.height
                text: modelData.title
                Accessible.role: Accessible.RadioButton
                Accessible.checked: isOn
                onClicked: segments.picked(modelData.value)

                contentItem: Text {
                    text: option.text
                    color: option.isOn ? Theme.text : Theme.dim
                    font { pixelSize: Theme.title; weight: Font.Medium }
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }
                background: Rectangle {
                    radius: height / 2
                    color: option.isOn ? Qt.rgba(1, 1, 1, 0.16) : option.hovered ? Qt.rgba(1, 1, 1, 0.05) : "transparent"
                    border { width: option.visualFocus ? 1 : 0; color: Theme.accent }
                }
            }
        }
    }
}
