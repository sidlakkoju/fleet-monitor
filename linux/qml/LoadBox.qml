import QtQuick
import Fleety.Core

Box {
    id: box

    readonly property var data_: { Fleet.historyRevision; Fleet.place; return Fleet.loadPage() }

    title: "load over time"
    note: chart.note
    accent: Theme.cpu

    Segments {
        width: parent.width
        options: [{ value: "day", title: "Day" }, { value: "week", title: "Week" }, { value: "month", title: "Month" }, { value: "year", title: "Year" }]
        current: Settings.loadRange
        onPicked: value => Settings.loadRange = value
    }
    ChartView {
        id: chart
        visible: box.data_.state === "ready"
        tracks: box.data_.tracks ?? []
        ceiling: 100
        range: Settings.loadRange
        start: box.data_.start ?? 0
        end: box.data_.end ?? 1
        format: value => Units.percent(value).trim()
    }
    Prose {
        visible: text !== ""
        width: parent.width
        text: box.data_.problem || ({ loading: "Loading", empty: "Nothing logged yet." }[box.data_.state] ?? "")
    }
}
