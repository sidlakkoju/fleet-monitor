import QtQuick
import QtQuick.Controls
import Fleety.Core

Window {
    id: panel

    signal openWanted()
    signal settingsWanted()
    signal quitWanted()

    readonly property int tallest: 640

    flags: Qt.FramelessWindowHint | Qt.Tool
    color: "transparent"
    width: Math.round(320 * Theme.scale)
    height: Math.min(inner.implicitHeight + 28, tallest)
    title: "Fleety"

    Shortcut { sequence: "Escape"; onActivated: panel.hide() }

    Rectangle {
        anchors.fill: parent
        radius: 12
        color: "#F216191D"
        border { width: 1; color: Qt.rgba(1, 1, 1, 0.14) }

        Column {
            id: inner
            x: 14
            y: 14
            width: parent.width - 28
            spacing: 12

            Prose { visible: Fleet.devices.length === 0; text: Fleet.vaultNotice || "No machines yet" }
            Flickable {
                width: parent.width
                height: Math.min(rows.implicitHeight, 400)
                contentHeight: rows.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                Column {
                    id: rows
                    width: parent.width
                    spacing: 14

                    Repeater {
                        model: Fleet.devices

                        AbstractButton {
                            id: row

                            required property var modelData
                            readonly property var machine: modelData

                            width: rows.width
                            implicitHeight: words.implicitHeight
                            opacity: pressed ? 0.6 : 1
                            Accessible.name: machine.name + ", " + machine.statusText
                            onClicked: {
                                Fleet.go(machine.id)
                                Fleet.showsEnergy = false
                                panel.openWanted()
                            }

                            contentItem: Item {}
                            background: Column {
                                id: words
                                width: row.width
                                spacing: 5

                                Item {
                                    width: parent.width
                                    height: name.implicitHeight

                                    StatusDot { id: dot; machine: row.machine; anchors.verticalCenter: parent.verticalCenter }
                                    Mono { id: name; value: row.machine.name; isBold: true; font.pixelSize: Theme.title; anchors { left: dot.right; leftMargin: 6; right: state.left; rightMargin: 8 } }
                                    Mono {
                                        id: state
                                        isSmall: true
                                        color: Theme.dim
                                        value: row.machine.isOnline ? "up " + Units.duration(row.machine.sample.host.uptime) : row.machine.statusText
                                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                                    }
                                }
                                Loader {
                                    width: parent.width
                                    active: row.machine.hasSample
                                    visible: active
                                    opacity: row.machine.isStale ? 0.5 : 1
                                    sourceComponent: Column {
                                        spacing: 5

                                        MeterRow { label: "cpu"; spoken: "CPU"; percent: row.machine.sample.cpu.total }
                                        MeterRow { label: "mem"; spoken: "Memory"; percent: row.machine.sample.mem.usedPercent }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Rectangle { visible: Fleet.hasAIAccounts; width: parent.width; height: 1; color: Theme.unlit }
            AbstractButton {
                visible: Fleet.hasAIAccounts
                width: parent.width
                implicitHeight: limits.implicitHeight
                Accessible.name: "AI usage"
                onClicked: {
                    Fleet.go("ai")
                    panel.openWanted()
                }
                contentItem: Item {}
                background: Column {
                    id: limits
                    spacing: 6

                    Item {
                        width: parent.width
                        height: heading.implicitHeight

                        Mono { id: heading; value: "ai usage"; color: Theme.ai; isBold: true }
                        Mono { value: "left · resets in"; isSmall: true; color: Theme.dim; anchors { right: parent.right; baseline: heading.baseline } }
                    }
                    AIRows {}
                }
            }
            Rectangle { width: parent.width; height: 1; color: Theme.unlit }
            Item {
                width: parent.width
                height: open.implicitHeight

                ToolButton { id: open; text: "Open Fleety"; onClicked: panel.openWanted() }
                ToolButton {
                    icon.name: "settings-configure"
                    Accessible.name: "Settings"
                    anchors { right: quit.left; rightMargin: 4 }
                    onClicked: panel.settingsWanted()
                }
                ToolButton { id: quit; icon.name: "application-exit"; Accessible.name: "Quit Fleety"; anchors.right: parent.right; onClicked: panel.quitWanted() }
            }
        }
    }
}
