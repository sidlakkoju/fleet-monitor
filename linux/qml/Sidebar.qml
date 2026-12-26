import QtQuick
import QtQuick.Controls
import Fleety.Core

Rectangle {
    id: sidebar

    color: Theme.sidebar
    signal settingsWanted()
    signal removeWanted(var machine)

    function summary(sample) {
        const parts = ["cpu " + Units.percent(sample.cpu.total).trim(), "mem " + Units.percent(sample.mem.usedPercent).trim()]
        if (sample.energy) parts.push(Units.fixed(sample.energy.watts, 0) + " W")
        return parts.join(" · ")
    }

    component Entry: AbstractButton {
        id: entry

        property string place
        readonly property bool isOn: Fleet.place === place

        width: parent ? parent.width : 0
        onClicked: Fleet.go(place)
        Accessible.role: Accessible.ListItem
        Accessible.selected: isOn
        background: Rectangle {
            radius: 8
            color: entry.isOn ? Theme.selection : entry.hovered ? Qt.rgba(1, 1, 1, 0.05) : "transparent"
            border { width: entry.visualFocus && !entry.isOn ? 1 : 0; color: Theme.accent }
        }
    }
    component Shortcut_: Entry {
        id: item

        property string icon_

        implicitHeight: Math.round(32 * Theme.scale)
        contentItem: Item {
            Drawing { visible: !item.icon_; path: sparkles; color: sign.color; x: 8; anchors.verticalCenter: parent.verticalCenter }
            Glyph { id: sign; visible: !!item.icon_; name: item.icon_; size: 16; color: item.isOn ? "white" : Theme.accent; x: 8; anchors.verticalCenter: parent.verticalCenter }
            Prose { text: item.text; color: Theme.text; font.pixelSize: Theme.title; anchors { left: sign.right; leftMargin: 10; verticalCenter: parent.verticalCenter } }
        }
    }

    Flickable {
        id: scroll
        anchors { fill: parent; margins: 10; bottomMargin: footer.height }
        contentHeight: list.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: scroll.contentHeight > scroll.height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff }

        Column {
            id: list
            width: parent.width
            spacing: 2

            Shortcut_ { place: "all"; text: "All devices"; icon_: "view-grid-symbolic" }
            Shortcut_ { place: "ai"; text: "AI usage"; icon_: ""; visible: Fleet.hasAIAccounts || Fleet.place === "ai" }
            Prose { text: "Devices"; visible: Fleet.devices.length > 0; leftPadding: 8; topPadding: 12; bottomPadding: 2; font { pixelSize: Theme.small; weight: Font.DemiBold } }
            Repeater {
                model: Fleet.devices

                Entry {
                    id: row

                    required property var modelData
                    required property int index
                    readonly property var machine: modelData
                    readonly property var warning: machine.isOnline ? machine.sample.warnings[0] : undefined

                    place: machine.id
                    implicitHeight: words.implicitHeight + 12
                    Accessible.name: machine.name + ", " + summary.value.replace(/ +/g, " ")

                    contentItem: Item {
                        StatusDot { id: dot; machine: row.machine; x: 4; anchors.verticalCenter: parent.verticalCenter }
                        Column {
                            id: words
                            spacing: 2
                            anchors { left: dot.right; leftMargin: 8; right: sign.left; rightMargin: 2; verticalCenter: parent.verticalCenter }

                            Prose { text: row.machine.name; color: Theme.text; font.pixelSize: Theme.title; elide: Text.ElideRight; wrapMode: Text.NoWrap; width: parent.width }
                            Mono {
                                id: summary
                                isSmall: true
                                opacity: 0.7
                                width: parent.width
                                value: row.machine.isOnline ? sidebar.summary(row.machine.sample) : row.machine.statusText
                            }
                        }
                        Glyph {
                            id: sign
                            visible: !!row.warning
                            width: visible ? 15 : 0
                            size: 15
                            name: "dialog-warning-symbolic"
                            color: row.warning ? Theme.level(row.warning) : Theme.caution
                            anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }

                            HoverHandler { id: signHover }
                            ToolTip.visible: signHover.hovered
                            ToolTip.text: row.warning?.text ?? ""
                            ToolTip.delay: 400
                        }
                    }
                    TapHandler {
                        acceptedButtons: Qt.RightButton
                        enabled: !row.machine.isLocal
                        onTapped: menu.popup()
                    }
                    Menu {
                        id: menu

                        MenuItem { text: "Edit…"; icon.name: "document-edit"; onTriggered: Fleet.showSheet("edit", row.machine.id) }
                        MenuItem { text: "Move Up"; icon.name: "arrow-up"; enabled: Fleet.machines[0] !== row.machine; onTriggered: Fleet.move(row.machine.id, -1) }
                        MenuItem { text: "Move Down"; icon.name: "arrow-down"; enabled: Fleet.machines[Fleet.machines.length - 1] !== row.machine; onTriggered: Fleet.move(row.machine.id, 1) }
                        MenuSeparator {}
                        MenuItem { text: "Remove…"; icon.name: "edit-delete"; onTriggered: sidebar.removeWanted(row.machine) }
                    }
                }
            }
        }
    }
    Item {
        id: footer
        width: parent.width
        height: 48
        anchors.bottom: parent.bottom

        ToolButton {
            text: "Add device"
            icon.name: "list-add"
            anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter }
            onClicked: addMenu.popup(this, 0, -addMenu.implicitHeight)

            Menu {
                id: addMenu

                MenuItem { text: "Paste Setup Code…"; icon.name: "edit-paste"; onTriggered: Fleet.showSheet("paste") }
                MenuItem { text: "Add by Hand…"; icon.name: "document-edit"; onTriggered: Fleet.showSheet("add") }
            }
        }
        ToolButton {
            icon.name: "settings-configure"
            anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
            Accessible.name: "Settings"
            ToolTip.visible: hovered
            ToolTip.text: "Settings"
            ToolTip.delay: 600
            onClicked: sidebar.settingsWanted()
        }
    }
}
