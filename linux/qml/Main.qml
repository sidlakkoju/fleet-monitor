import QtQuick
import QtQuick.Controls
import org.kde.kirigami as Kirigami
import Fleety.Core

ApplicationWindow {
    id: window

    property alias panel: panel
    readonly property var current: Fleet.current
    readonly property string pageTitle: Fleet.place === "ai" ? "AI usage" : Fleet.place === "all" || !current ? "All devices" : current.name
    signal openWanted()
    signal quitWanted()
    signal panelWanted()

    function showSettings() { settings.showTab(0) }
    function showPanel() { panelWanted() }
    function scrollTo(y) { pages.item.contentY = Math.max(0, Math.min(y, pages.item.contentHeight - pages.item.height)) }
    function remove(machine) {
        removal.machineID = machine.id
        removal.name = machine.name
        removal.open()
    }

    title: pageTitle
    visible: false
    width: Settings.window("width", 1120)
    height: Settings.window("height", 780)
    minimumWidth: 660
    minimumHeight: 420
    color: Theme.background
    onWidthChanged: saver.restart()
    onHeightChanged: saver.restart()

    Timer {
        id: saver
        interval: 800
        onTriggered: {
            if (window.visibility !== Window.Windowed) return
            Settings.setWindow("width", window.width)
            Settings.setWindow("height", window.height)
        }
    }

    Shortcut { sequences: [StandardKey.New]; onActivated: Fleet.showSheet("paste") }
    Shortcut { sequence: "Ctrl+Shift+N"; onActivated: Fleet.showSheet("add") }
    Shortcut { sequence: "Ctrl+1"; onActivated: Fleet.showsEnergy = false }
    Shortcut { sequence: "Ctrl+2"; onActivated: Fleet.showsEnergy = true }
    Shortcut { sequence: "Ctrl+3"; onActivated: Fleet.go("ai") }
    Shortcut { sequence: "Ctrl+,"; onActivated: window.showSettings() }
    Shortcut { sequence: "F9"; onActivated: split.showsSidebar = !split.showsSidebar }
    Shortcut { sequences: [StandardKey.Close]; onActivated: window.close() }
    Shortcut { sequence: "Ctrl+Q"; onActivated: window.quitWanted() }

    Item {
        id: split

        property bool showsSidebar: Settings.window("showsSidebar", true).toString() === "true"
        property real sidebarWidth: Number(Settings.window("sidebarWidth", 240))

        anchors.fill: parent
        onShowsSidebarChanged: Settings.setWindow("showsSidebar", showsSidebar)

        Sidebar {
            id: sidebar
            visible: split.showsSidebar
            width: split.showsSidebar ? split.sidebarWidth : 0
            height: parent.height
            onSettingsWanted: window.showSettings()
            onRemoveWanted: machine => window.remove(machine)
        }
        Rectangle { id: edge; x: sidebar.width; visible: split.showsSidebar; width: 1; height: parent.height; color: Qt.rgba(1, 1, 1, 0.08) }
        MouseArea {
            property real grabbed

            visible: split.showsSidebar
            x: sidebar.width - 3
            z: 2
            width: 7
            height: parent.height
            cursorShape: Qt.SplitHCursor
            preventStealing: true
            onPressed: mouse => grabbed = mouse.x
            onPositionChanged: mouse => split.sidebarWidth = Math.max(190, Math.min(340, x + 3 + mouse.x - grabbed))
            onReleased: Settings.setWindow("sidebarWidth", split.sidebarWidth)
        }

        Item {
            anchors { left: edge.right; right: parent.right; top: parent.top; bottom: parent.bottom }
            anchors.leftMargin: split.showsSidebar ? 0 : -1

            Item {
                id: header
                width: parent.width
                height: Math.round(52 * Theme.scale)

                ToolButton {
                    id: toggle
                    icon.name: "sidebar-expand-left-symbolic"
                    anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter }
                    Accessible.name: "Toggle sidebar"
                    ToolTip.visible: hovered
                    ToolTip.text: "Toggle sidebar (F9)"
                    ToolTip.delay: 600
                    onClicked: split.showsSidebar = !split.showsSidebar
                }
                Text {
                    text: window.pageTitle
                    textFormat: Text.PlainText
                    color: Theme.text
                    elide: Text.ElideRight
                    font { pixelSize: Math.round(16 * Theme.scale); weight: Font.DemiBold }
                    anchors { left: toggle.right; leftMargin: 8; right: mode.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
                }
                Segments {
                    id: mode
                    visible: Fleet.canShowEnergy
                    options: [{ value: "performance", title: "Performance" }, { value: "energy", title: "Energy" }]
                    current: Fleet.showsEnergy ? "energy" : "performance"
                    onPicked: value => Fleet.showsEnergy = value === "energy"
                    anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
                }
            }
            Loader {
                id: pages

                readonly property string key: Fleet.page + " " + Fleet.place

                onKeyChanged: {
                    sourceComponent = undefined
                    sourceComponent = Qt.binding(() => ({ overview: overview, detail: detail, energy: energy, ai: ai })[Fleet.page])
                }
                anchors { left: parent.left; right: parent.right; top: header.bottom; bottom: parent.bottom }
                sourceComponent: ({ overview: overview, detail: detail, energy: energy, ai: ai })[Fleet.page]
            }
        }
    }

    Component { id: overview; Overview {} }
    Component { id: detail; Detail { machine: Fleet.current } }
    Component { id: energy; Energy { onPriceWanted: settings.showTab(0) } }
    Component { id: ai; AIUsage {} }

    Sheets {}
    RemoveDialog { id: removal }
    SettingsWindow {
        id: settings
        visible: false
        onEditWanted: (sheet, machine) => {
            Fleet.showSheet(sheet, machine)
            window.openWanted()
        }
    }
    TrayPanel {
        id: panel
        visible: false
        onOpenWanted: { hide(); window.openWanted() }
        onSettingsWanted: { hide(); window.showSettings() }
        onQuitWanted: window.quitWanted()
    }
}
