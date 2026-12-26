import QtQuick
import Fleety.Core

Box {
    id: box

    property var page
    property bool showsVirtual: false
    readonly property var sample: page.sample
    readonly property int virtualCount: sample.virtualNet.length

    title: "net"
    note: virtualCount > 0 ? "total excludes virtual" : ""
    accent: Theme.network

    FlowGraph {
        up: ({ name: "down", arrow: "↓", series: box.page.series("netDown"), color: Theme.network })
        down: ({ name: "up  ", arrow: "↑", series: box.page.series("netUp"), color: Theme.upload })
    }
    RateTable {
        titles: ["down", "up"]
        rows: box.sample.physicalNet.concat(box.showsVirtual ? box.sample.virtualNet : []).map(n => ({
            name: n.name, first: n.rx, second: n.tx, isDim: !!n.virtual,
            note: Units.bytes(n.rxTotal).trim() + " down, " + Units.bytes(n.txTotal).trim() + " up since boot" + (n.virtual ? ", virtual" : "")
        }))
    }
    LinkText {
        visible: box.virtualCount > 0
        width: parent.width
        text: box.showsVirtual ? "Hide virtual" : "Show " + box.virtualCount + " virtual"
        onClicked: box.showsVirtual = !box.showsVirtual
    }
}
