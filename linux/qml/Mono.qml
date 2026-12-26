import QtQuick

Text {
    property string value
    property bool isSmall: false
    property bool isBold: false

    text: value.replace(/ /g, "\u00a0")
    textFormat: Text.PlainText
    color: Theme.text
    font.family: Theme.mono
    font.pixelSize: isSmall ? Theme.small : Theme.figure
    font.weight: isBold ? Font.DemiBold : Font.Normal
    elide: Text.ElideRight
}
