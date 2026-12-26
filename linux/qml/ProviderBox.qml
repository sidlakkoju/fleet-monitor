import QtQuick
import Fleety.Core

Box {
    id: box

    property var panel
    property string range
    property real start
    property real end
    property real tokenStart
    property real tokenEnd
    readonly property var accounts: panel.accounts ?? []
    readonly property bool hasOne: accounts.length === 1
    readonly property real room: width - 28
    readonly property bool isThree: room >= 820 && hasOne
    readonly property bool isTwo: !isThree && room >= 560
    readonly property real limitWidth: Math.round(230 * Theme.scale)

    title: panel.name
    note: hasOne ? accounts[0].plan : ""
    accent: panel.color

    Item {
        id: body

        readonly property real third: Math.floor((width - box.limitWidth - 48) / 2)

        width: parent.width
        implicitHeight: box.isThree ? Math.max(list.implicitHeight, used.implicitHeight) : list.implicitHeight + (used.active ? used.implicitHeight + (box.accounts.length ? 18 : 0) : 0)

        Column {
            id: list
            width: box.isThree && used.active ? parent.width - body.third - 24 : parent.width
            spacing: 18

            Repeater {
                model: box.accounts.length

                Item {
                    id: row

                    readonly property var account: box.accounts[index] ?? { windows: [], facts: [], tracks: [], source: "", plan: "", problemText: "" }
                    readonly property bool isSplit: (box.isThree || box.isTwo) && chart.visible

                    width: list.width
                    implicitHeight: isSplit ? Math.max(limits.implicitHeight, chart.implicitHeight) : limits.implicitHeight + (chart.visible ? 18 + chart.implicitHeight : 0)

                    AccountLimits {
                        id: limits
                        account: row.account
                        note: box.hasOne ? "" : row.account.plan
                        width: !row.isSplit ? parent.width : box.isThree ? box.limitWidth : Math.floor((parent.width - 24) / 2)
                    }
                    ChartView {
                        id: chart
                        visible: row.account.tracks.length > 0
                        x: row.isSplit ? limits.width + 24 : 0
                        y: row.isSplit ? 0 : limits.implicitHeight + 18
                        width: parent.width - x
                        heading: "Limit left over time"
                        summary: "now"
                        tracks: row.account.tracks
                        ceiling: 100
                        range: box.range
                        start: Math.max(box.start, row.account.start ?? 0)
                        end: box.end
                        format: value => Units.percent(value).trim() + " left"
                    }
                }
            }
        }
        Loader {
            id: used
            active: !!box.panel.tokens
            x: box.isThree ? parent.width - width : 0
            y: box.isThree || !box.accounts.length ? 0 : list.implicitHeight + 18
            width: box.isThree ? body.third : parent.width
            sourceComponent: Column {
                spacing: 8

                ChartView {
                    heading: "Tokens per " + barName
                    note: isPicked ? pickedLabel + ": " + Units.tokens(Math.max(0, valueOf(box.panel.tokens.track))) : box.panel.tokens.tokensText + " total"
                    isBars: true
                    showsKey: false
                    quantity: "tokens"
                    tracks: [box.panel.tokens.track]
                    range: box.range
                    start: box.tokenStart
                    end: box.tokenEnd
                }
                Repeater {
                    model: box.panel.tokens?.models ?? []

                    Item {
                        required property var modelData

                        width: parent.width
                        height: model.implicitHeight

                        Mono { id: model; value: modelData.name; color: Theme.dim; elide: Text.ElideMiddle; width: Math.min(implicitWidth, parent.width - 70) }
                        Mono { value: modelData.value; anchors.right: parent.right }
                    }
                }
            }
        }
    }
}
