import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Fleety.Core

Sheet {
    id: sheet

    title: "Set up this computer"
    Component.onCompleted: Setup.isWatching = true
    Component.onDestruction: Setup.isWatching = false

    component Choice: RowLayout {
        id: choice

        property string name
        property string about
        property string detail
        property string action
        property bool isOn
        signal picked(bool on)

        width: parent.width
        spacing: 14

        ColumnLayout {
            spacing: 3

            Prose { text: choice.name; color: Theme.text; font { pixelSize: Theme.title; weight: Font.DemiBold } Layout.fillWidth: true }
            Prose { text: choice.about; Layout.fillWidth: true }
            Prose { visible: text !== ""; text: choice.detail; color: Theme.text; Layout.fillWidth: true }
        }
        BusyIndicator { visible: Setup.busy === choice.action; Layout.preferredWidth: 26; Layout.preferredHeight: 26 }
        Switch {
            id: toggle
            enabled: Setup.isReady && Setup.canMonitor && Setup.busy === ""
            checked: choice.isOn
            Accessible.name: choice.name
            onToggled: {
                choice.picked(checked)
                checked = Qt.binding(() => choice.isOn)
            }
        }
    }

    component Step: Rectangle {
        id: step

        property string text
        property string button
        property string action
        signal taken()

        width: parent.width
        implicitHeight: row.implicitHeight + 20
        radius: 10
        color: Qt.rgba(1, 1, 1, 0.05)

        RowLayout {
            id: row
            spacing: 12
            anchors { left: parent.left; right: parent.right; leftMargin: 12; rightMargin: 12; verticalCenter: parent.verticalCenter }

            Prose { text: step.text; color: Theme.text; Layout.fillWidth: true }
            BusyIndicator { visible: Setup.busy === step.action; Layout.preferredWidth: 24; Layout.preferredHeight: 24 }
            Button { visible: step.button !== ""; text: step.button; enabled: Setup.busy === ""; onClicked: step.taken() }
        }
    }

    Choice {
        name: "Background monitoring"
        about: "Keeps the energy history and lets your other devices see this computer."
        action: "monitoring"
        isOn: Setup.monitors
        onPicked: on => Setup.setMonitors(on)
    }
    Choice {
        name: "AI usage"
        about: "Shows what is left of your Claude, Codex and Grok plans."
        detail: Setup.isReady ? Setup.aiTools : ""
        action: "ai"
        isOn: Setup.readsAI
        onPicked: on => Setup.setReadsAI(on)
    }
    Prose { visible: Setup.problem !== ""; width: parent.width; color: Theme.critical; text: Setup.problem }
    Repeater {
        model: Setup.steps

        Step {
            required property var modelData

            text: modelData.text
            button: modelData.button
            action: modelData.id
            onTaken: Setup.take(modelData.id)
        }
    }
    Step {
        visible: Setup.canPair && Setup.pairingCode.length === 0
        text: "See this computer on your iPhone."
        button: "Show code"
        action: "pair"
        onTaken: Setup.showCode()
    }
    Row {
        visible: Setup.pairingCode.length > 0
        width: parent.width
        spacing: 16

        Canvas {
            readonly property var rows: Setup.pairingCode
            readonly property int module: rows.length ? Math.floor(196 / (rows.length + 6)) : 1

            width: module * (rows.length + 6)
            height: width
            Accessible.name: "Setup code as a QR code"
            onRowsChanged: requestPaint()
            onPaint: {
                const context = getContext("2d")
                context.fillStyle = "white"
                context.fillRect(0, 0, width, height)
                context.fillStyle = "black"
                for (let y = 0; y < rows.length; ++y)
                    for (let x = 0; x < rows.length; ++x)
                        if (rows[y][x] === "1") context.fillRect((x + 3) * module, (y + 3) * module, module, module)
            }
        }
        Prose { width: parent.width - 212; color: Theme.text; text: "Scan this in Fleety. It works once, for 10 minutes." }
    }

    footer: DialogButtonBox {
        Button {
            text: Setup.monitors || Setup.readsAI ? "Done" : "Not now"
            highlighted: Setup.monitors
            DialogButtonBox.buttonRole: DialogButtonBox.RejectRole
        }
    }
}
