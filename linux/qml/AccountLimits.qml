import QtQuick
import Fleety.Core

Column {
    id: limits

    property var account
    property string note

    spacing: 10

    ChartHeading { title: "Limits left"; note: limits.note }
    Prose { visible: !!limits.account.problemText; width: parent.width; color: Theme.caution; text: limits.account.problemText }
    Repeater {
        model: limits.account.windows.length

        Column {
            readonly property var limit: limits.account.windows[index] ?? { name: "", left: 0, leftText: "", resetText: "", color: "transparent" }

            width: parent.width
            spacing: 4
            opacity: limits.account.isStale ? 0.5 : 1

            Item {
                width: parent.width
                height: name.implicitHeight

                Mono { id: name; value: limit.name; width: Math.min(implicitWidth, number.x - 8) }
                Mono { id: number; value: limit.leftText; isBold: true; anchors.right: parent.right }
            }
            BlockMeter { width: parent.width; height: 9; percent: limit.left; accent: limit.color }
            Mono { value: limit.resetText; isSmall: true; color: Theme.dim; width: parent.width }
        }
    }
    Repeater {
        model: limits.account.facts

        Item {
            required property var modelData

            width: parent.width
            height: fact.implicitHeight

            Mono { id: fact; value: modelData.name; color: Theme.dim }
            Mono { value: modelData.value; anchors.right: parent.right }
        }
    }
    Mono { value: limits.account.source; isSmall: true; color: Theme.dim; width: parent.width; elide: Text.ElideNone; wrapMode: Text.Wrap; text: value }
}
