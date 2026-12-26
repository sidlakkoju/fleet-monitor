import QtQuick
import QtQuick.Controls
import Fleety.Core

Scroller {
    id: page

    property int tick
    readonly property string range: Settings.aiRange
    readonly property var data_: { tick; Fleet.aiRevision; return Fleet.aiPage() }

    Timer { running: page.visible; interval: 30000; repeat: true; onTriggered: ++page.tick }
    Segments {
        width: parent.width
        options: [{ value: "day", title: "Day" }, { value: "week", title: "Week" }, { value: "month", title: "Month" }]
        current: page.range
        onPicked: value => Settings.aiRange = value
    }
    BusyIndicator { visible: page.data_.state === "loading"; anchors.horizontalCenter: parent.horizontalCenter }
    TokensBox {
        visible: tokens.providers.length > 0
        width: parent.width
        tokens: page.data_.tokens
        range: page.data_.range
    }
    Repeater {
        model: page.data_.panels.length

        ProviderBox {
            width: parent.width
            panel: page.data_.panels[index] ?? { name: "", color: "transparent" }
            range: page.data_.range
            start: page.data_.start
            end: page.data_.end
            tokenStart: page.data_.tokens.start
            tokenEnd: page.data_.tokens.end
        }
    }
    Repeater {
        model: page.data_.missing

        Prose { required property string modelData; width: page.room; text: modelData }
    }
    Column {
        visible: page.data_.state === "empty"
        width: parent.width
        topPadding: 60
        spacing: 10

        Prose { text: "No AI plans"; color: Theme.text; font { pixelSize: 18; weight: Font.DemiBold } anchors.horizontalCenter: parent.horizontalCenter }
        Prose {
            width: Math.min(parent.width, 420)
            anchors.horizontalCenter: parent.horizontalCenter
            horizontalAlignment: Text.AlignHCenter
            text: "Run this on a machine where you use Claude Code, Codex or Grok Build. The limits and tokens show up here a minute later."
        }
        CommandText { command: "~/.local/bin/fleet-agent -ai-usage on"; anchors.horizontalCenter: parent.horizontalCenter }
    }
}
