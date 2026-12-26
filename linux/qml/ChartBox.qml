import QtQuick
import Fleety.Core

Box {
    id: box

    property alias tracks: view.tracks
    property alias isBars: view.isBars
    property alias fills: view.fills
    property alias range: view.range
    property alias start: view.start
    property alias end: view.end
    property alias format: view.format
    property alias showsShares: view.showsShares
    signal sharesToggled()

    visible: tracks.length > 0
    note: view.note

    ChartView { id: view; canShowShares: true; onSharesToggled: box.sharesToggled() }
}
