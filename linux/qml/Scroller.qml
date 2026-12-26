import QtQuick
import QtQuick.Controls

Flickable {
    id: page

    default property alias content: inner.data
    property alias spacing: inner.spacing
    property real sidePadding: 16
    readonly property real room: width - sidePadding - Math.max(sidePadding, bar.visible ? bar.width + 6 : 0)

    contentWidth: width
    contentHeight: inner.implicitHeight + 32
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    pixelAligned: true
    ScrollBar.vertical: ScrollBar { id: bar; policy: page.contentHeight > page.height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff }

    Column {
        id: inner
        x: page.sidePadding
        y: 12
        width: page.room
        spacing: 16
    }
}
