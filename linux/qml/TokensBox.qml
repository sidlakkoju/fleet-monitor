import QtQuick
import Fleety.Core

Box {
    id: box

    property var tokens
    property string range
    readonly property bool isWide: width - 28 >= 640
    readonly property var amounts: tokens.providers.map(p => bars.isPicked ? Math.max(0, bars.valueOf(p.track)) : p.tokens)
    readonly property real total: amounts.reduce((sum, count) => sum + count, 0)

    title: "tokens used"
    note: tokens.isScanning ? "still counting" : "all providers"
    accent: Theme.ai

    Item {
        width: parent.width
        implicitHeight: box.isWide ? Math.max(left.implicitHeight, bars.implicitHeight) : left.implicitHeight + 14 + bars.implicitHeight

        Column {
            id: left
            width: box.isWide ? Math.round(230 * Theme.scale) : parent.width
            spacing: 8

            Column {
                Text { text: Units.tokens(box.total); color: Theme.text; font { pixelSize: Math.round(30 * Theme.scale); weight: Font.Bold } }
                Mono { value: bars.isPicked ? bars.pickedLabel : ({ day: "last 24 hours", week: "last 7 days", month: "last 30 days" })[box.range] ?? ""; isSmall: true; color: Theme.dim }
            }
            Repeater {
                model: box.tokens.providers.length

                Item {
                    readonly property var provider: box.tokens.providers[index] ?? { name: "", color: "transparent" }
                    readonly property real amount: box.amounts[index] ?? 0

                    width: parent.width
                    height: name.implicitHeight

                    Rectangle { width: 10; height: 10; radius: 2; color: provider.color; anchors.verticalCenter: parent.verticalCenter }
                    Mono { id: name; value: provider.name; x: 18; width: Math.min(implicitWidth, count.x - 26) }
                    Mono { id: count; value: Units.tokens(amount) + Units.percent(box.total > 0 ? amount / box.total * 100 : 0).padStart(6); anchors.right: parent.right }
                }
            }
        }
        ChartView {
            id: bars
            x: box.isWide ? left.width + 24 : 0
            y: box.isWide ? 0 : left.implicitHeight + 14
            width: parent.width - x
            heading: "Tokens per " + barName
            note: ""
            isBars: true
            showsKey: false
            quantity: "tokens"
            tracks: box.tokens.tracks
            range: box.range
            start: box.tokens.start
            end: box.tokens.end
        }
    }
    FactGrid { minimum: 96; facts: (bars.isPicked ? box.tokens.barKinds[bars.pickedStart.toFixed(0)] : undefined) ?? box.tokens.kinds }
}
