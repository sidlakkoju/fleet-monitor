import QtQuick
import Fleety.Core

Scroller {
    id: page

    readonly property int columns: Math.max(1, Math.floor((room + 16) / (350 + 16)))

    Banner { visible: Fleet.vaultNotice !== ""; icon: "lock-symbolic"; text: Fleet.vaultNotice }
    Banner {
        visible: Fleet.nothingAnswers
        icon: "network-disconnect-symbolic"
        text: "No other machine answers. Check that Tailscale is connected on this computer."
    }
    EmptyFleet { visible: Fleet.devices.length === 0 && Fleet.vaultNotice === "" }
    Grid {
        width: parent.width
        columns: page.columns
        spacing: 16

        AICard { width: page.cardWidth }
        Repeater {
            model: Fleet.devices

            MachineCard {
                required property var modelData

                machine: modelData
                width: page.cardWidth
            }
        }
    }

    readonly property real cardWidth: Math.floor((room + 16) / columns) - 16
}
