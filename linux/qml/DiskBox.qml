import QtQuick
import Fleety.Core

Box {
    id: box

    property var page
    readonly property var sample: page.sample

    title: "disk"
    accent: Theme.disk

    Repeater {
        model: box.sample.disks.length

        Column {
            readonly property var disk: box.sample.disks[index] ?? { mount: "", fs: "", usedPercent: 0, free: 0 }

            width: parent.width
            spacing: 4

            Item {
                width: parent.width
                height: mount.implicitHeight

                Mono { id: mount; value: disk.mount; elide: Text.ElideMiddle; width: parent.width - fs.width - 8 }
                Mono { id: fs; value: disk.fs; isSmall: true; color: Theme.dim; anchors { right: parent.right; baseline: mount.baseline } }
            }
            MeterRow { label: "used"; spoken: "Disk " + disk.mount; percent: disk.usedPercent; detail: (Units.bytes(disk.free).trim() + " free").padStart(13) }
        }
    }
    FlowGraph {
        visible: box.sample.diskIO.length > 0
        topPadding: 4
        up: ({ name: "read ", arrow: "↑", series: box.page.series("diskRead"), color: Theme.disk })
        down: ({ name: "write", arrow: "↓", series: box.page.series("diskWrite"), color: Theme.sensors })
    }
    RateTable {
        visible: box.sample.diskIO.length > 1
        titles: ["read", "write"]
        rows: box.sample.diskIO.map(d => ({ name: d.device, first: d.read, second: d.write }))
    }
}
