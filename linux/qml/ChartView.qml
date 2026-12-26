import QtQuick
import Fleety.Core

Column {
    id: view

    property var tracks: []
    property bool isBars: false
    property bool fills: false
    property bool showsKey: true
    property string quantity
    property real ceiling: 0
    property string range
    property real start
    property real end
    property string heading
    property string summary: "average"
    property bool canShowShares: false
    property bool showsShares: false
    readonly property bool isSwitchable: canShowShares && tracks.length > 1 // one track is always 100%
    readonly property real total: tracks.reduce((sum, track) => sum + Math.max(0, valueOf(track)), 0)
    signal sharesToggled()
    property var format: value => Units.fixed(value, 0)
    readonly property string barName: ({ day: "hour", week: "day", month: "day", year: "month" })[range] ?? ""
    property string note: chart.isPicked ? chart.pickedLabel : isBars ? "per " + barName + ", " + chart.unit : summary
    readonly property bool isPicked: chart.isPicked
    readonly property real pickedStart: chart.pickedStart
    readonly property string pickedLabel: chart.pickedLabel

    function valueOf(track) {
        chart.pickedLabel
        return chart.isPicked ? chart.pickedValue(track.id) : isBars ? track.sum : track.average
    }

    width: parent ? parent.width : 0
    spacing: 8

    ChartHeading { visible: view.heading !== ""; title: view.heading; note: view.note }
    HistoryChart {
        id: chart
        width: parent.width
        height: Math.round((view.isBars ? 170 : 150) * Theme.scale)
        tracks: view.tracks
        isBars: view.isBars
        fills: view.fills
        quantity: view.quantity
        range: view.range
        start: view.start
        end: view.end
        ceiling: view.ceiling
        textSize: Theme.small - 1
        hoverX: hover.hovered ? hover.point.position.x : -1

        HoverHandler { id: hover }
    }
    Column {
        visible: view.showsKey
        width: parent.width
        spacing: 6

        HoverHandler { enabled: view.isSwitchable; cursorShape: Qt.PointingHandCursor }
        TapHandler { enabled: view.isSwitchable; onTapped: view.sharesToggled() }
        Repeater {
            model: view.tracks.length

            Item {
                readonly property var track: view.tracks[index] ?? { id: "", name: "", color: "transparent", isEstimate: false, isDashed: false, average: -1, sum: 0 }
                readonly property real amount: view.valueOf(track)

                width: parent.width
                height: name.implicitHeight

                Row {
                    id: key
                    spacing: 2
                    anchors.verticalCenter: parent.verticalCenter

                    Repeater {
                        model: track.isDashed ? 2 : 1

                        Rectangle { width: track.isDashed ? 4 : 10; height: view.isBars ? 10 : 3; radius: 1.5; color: Theme.fade(track.color, track.isEstimate ? 0.6 : 1) }
                    }
                }
                Mono { id: name; value: track.name; x: 18; width: Math.min(implicitWidth, parent.width - 18 - number.width - 50) }
                Mono { visible: track.isEstimate; value: "est."; color: Theme.caution; anchors { left: name.right; leftMargin: 8 } }
                Mono { id: number; anchors.right: parent.right; value: amount < 0 && !view.isBars ? "–"
                                                                : view.isSwitchable && view.showsShares ? Units.share(Math.max(0, amount), view.total) : view.format(Math.max(0, amount)) }
            }
        }
    }
}
