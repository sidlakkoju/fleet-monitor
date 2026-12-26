import QtQuick
import QtQuick.Controls
import Fleety.Core

Scroller {
    id: page

    readonly property string range: Settings.energyRange
    readonly property var data_: { Fleet.historyRevision; Fleet.place; return Fleet.energyPage(Settings.price) }
    readonly property bool isReady: data_.state === "ready"
    readonly property bool isSingle: !!data_.isSingle
    signal priceWanted()

    Segments {
        width: parent.width
        options: [{ value: "day", title: "Day" }, { value: "week", title: "Week" }, { value: "month", title: "Month" }, { value: "year", title: "Year" }]
        current: page.range
        onPicked: value => Settings.energyRange = value
    }
    Repeater {
        model: page.data_.problems ?? []

        Banner { required property string modelData; text: modelData }
    }
    BusyIndicator { visible: page.data_.state === "loading"; anchors.horizontalCenter: parent.horizontalCenter }
    Column {
        visible: page.data_.state === "empty"
        width: parent.width
        topPadding: 60
        spacing: 10

        Glyph { name: "clock-symbolic"; size: 40; color: Theme.dim; anchors.horizontalCenter: parent.horizontalCenter }
        Prose { text: "Nothing logged yet"; color: Theme.text; font { pixelSize: 18; weight: Font.DemiBold } anchors.horizontalCenter: parent.horizontalCenter }
        Prose {
            width: Math.min(parent.width, 460)
            anchors.horizontalCenter: parent.horizontalCenter
            horizontalAlignment: Text.AlignHCenter
            text: page.data_.needsAgent ? "The history comes from fleet-agent, which logs all the time, also while Fleety is closed. Install it on this computer with ./install.sh. It needs no pairing here."
                                        : "The agent takes a reading every 15 seconds. Come back in a minute."
        }
    }
    Loader {
        width: parent.width
        active: page.isReady
        sourceComponent: PanelColumns {
            Box {
                column: 0
                title: "total"
                note: page.data_.caption
                accent: Theme.battery

                Item {
                    visible: page.data_.hasPower
                    width: parent.width
                    height: energy.implicitHeight

                    Text { id: energy; text: Units.energy(page.data_.wh); color: Theme.text; font { pixelSize: Math.round(26 * Theme.scale); weight: Font.Bold } }
                    Text {
                        text: Units.money(page.data_.wh / 1000 * Settings.price)
                        color: Theme.battery
                        font { pixelSize: Math.round(22 * Theme.scale); weight: Font.DemiBold }
                        anchors { right: parent.right; baseline: energy.baseline }
                    }
                }
                FactGrid { facts: page.data_.facts }
                LinkText {
                    x: -8
                    visible: page.data_.hasPower
                    text: "$" + Units.price(Settings.price) + " per kWh"
                    onClicked: page.priceWanted()
                }
            }
            ChartBox {
                column: 0
                title: "energy"
                accent: Theme.battery
                isBars: true
                tracks: page.data_.energy ?? []
                range: page.range; start: page.data_.start; end: page.data_.end
                showsShares: Settings.energyShowsShares
                onSharesToggled: Settings.energyShowsShares = !Settings.energyShowsShares
                format: wh => Units.energy(wh) + " · " + Units.money(wh / 1000 * Settings.price)
            }
            ChartBox {
                column: 1
                title: "power"
                accent: Theme.sensors
                fills: page.isSingle
                tracks: page.data_.power ?? []
                range: page.range; start: page.data_.start; end: page.data_.end
                showsShares: Settings.powerShowsShares
                onSharesToggled: Settings.powerShowsShares = !Settings.powerShowsShares
                format: value => Units.watts(value).trim()
            }
            Banner {
                visible: page.isSingle && !page.data_.hasPower
                icon: "battery-missing-symbolic"
                text: "This machine reports no power readings, so there is no energy to show."
            }
            Box {
                column: 1
                visible: !!page.data_.battery
                title: "battery"
                note: page.data_.caption
                accent: Theme.battery

                FactGrid { facts: page.data_.battery ?? [] }
            }
            Box {
                column: 0
                visible: !!page.data_.parts
                title: "where the numbers come from"
                accent: Theme.dim

                Repeater {
                    model: page.data_.parts ?? []

                    Column {
                        required property var modelData

                        width: parent.width
                        spacing: 2

                        Item {
                            width: parent.width
                            height: part.implicitHeight

                            Mono { id: part; value: modelData.name }
                            Mono { value: modelData.measured ? "measured" : "estimated"; color: modelData.measured ? Theme.good : Theme.caution; anchors.right: parent.right }
                        }
                        Prose { width: parent.width; text: modelData.source }
                    }
                }
            }
            Repeater {
                model: page.data_.links ?? []

                EnergyLink {
                    required property var modelData

                    title: modelData.name
                    detail: modelData.detail
                    onClicked: Fleet.openEnergy(modelData.id)
                }
            }
            Prose { property int column: -1; visible: !page.isSingle; text: "Totals include estimates. Open a device to see what is measured." }
            Prose { property int column: -1; visible: !!page.data_.since; text: "Logging since " + page.data_.since + "." }
        }
    }
}
