import QtQuick
import QtQuick.Controls
import Fleety.Core

AbstractButton {
    id: card

    visible: Fleet.hasAIAccounts
    implicitHeight: box.implicitHeight
    opacity: pressed ? 0.6 : 1
    onClicked: Fleet.go("ai")
    Accessible.name: "AI usage"
    HoverHandler { cursorShape: Qt.PointingHandCursor }

    contentItem: Item {}
    background: Box {
        id: box
        width: card.width
        title: "ai usage"
        note: "left · resets in"
        accent: Theme.ai

        AIRows {}
    }
}
