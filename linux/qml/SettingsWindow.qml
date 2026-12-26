import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import Fleety.Core

ApplicationWindow {
    id: window

    signal editWanted(string sheet, string machine)

    function showTab(index) {
        tabs.currentIndex = index
        show()
        raise()
        requestActivate()
    }

    title: "Settings"
    width: 500
    height: 430
    minimumWidth: 420
    minimumHeight: 320
    color: Kirigami.Theme.backgroundColor

    header: TabBar {
        id: tabs

        TabButton { text: "General"; icon.name: "settings-configure" }
        TabButton { text: "Devices"; icon.name: "computer" }
    }
    Shortcut { sequences: ["Escape", StandardKey.Close]; onActivated: window.close() }

    StackLayout {
        anchors { fill: parent; margins: 20 }
        currentIndex: tabs.currentIndex

        ColumnLayout {
            spacing: 10

            CheckBox { text: "Show Fleety in the system tray"; checked: Settings.showsTray; onToggled: Settings.showsTray = checked }
            Prose {
                Layout.fillWidth: true
                text: "Fleety then stays in the tray after you close its window. It reads from your machines only while the window or the tray panel is open."
            }
            Kirigami.Separator { Layout.fillWidth: true; Layout.topMargin: 6; Layout.bottomMargin: 6 }
            RowLayout {
                Prose { text: "Price per kWh, $"; color: Theme.text; Layout.fillWidth: true }
                TextField {
                    id: price
                    Layout.preferredWidth: 100
                    horizontalAlignment: Text.AlignRight
                    placeholderText: Units.price(Settings.usualPrice)
                    Accessible.name: "Price per kWh in dollars"
                    Component.onCompleted: text = Units.price(Settings.price)
                    onTextEdited: {
                        const value = text === "" ? Settings.usualPrice : Units.parsePrice(text)
                        if (value >= 0) Settings.price = value
                    }
                }
            }
            Prose {
                readonly property bool isWrong: price.text !== "" && Units.parsePrice(price.text) < 0

                Layout.fillWidth: true
                color: isWrong ? Theme.critical : Theme.dim
                text: isWrong ? "Enter a number from 0 to 100." : "Used for the costs under Energy. Empty means $" + Units.price(Settings.usualPrice) + "."
            }
            Kirigami.Separator { Layout.fillWidth: true; Layout.topMargin: 6; Layout.bottomMargin: 6 }
            RowLayout {
                Prose { text: "This computer"; color: Theme.text; Layout.fillWidth: true }
                Button { text: "Set Up…"; onClicked: window.editWanted("setup", "") }
            }
            Item { Layout.fillHeight: true }
        }

        ColumnLayout {
            spacing: 10

            Prose { visible: Fleet.vaultNotice !== ""; Layout.fillWidth: true; color: Theme.caution; text: Fleet.vaultNotice }
            Button { visible: Fleet.vaultNotice !== ""; text: "Try again"; onClicked: Fleet.retryVault() }
            ScrollView {
                Layout.fillWidth: true
                Layout.fillHeight: true

                ListView {
                    model: Fleet.machines
                    clip: true
                    delegate: RowLayout {
                        required property var modelData

                        width: ListView.view.width
                        height: 46

                        ColumnLayout {
                            spacing: 2

                            Prose { text: modelData.name; color: Theme.text; Layout.fillWidth: true; elide: Text.ElideRight; wrapMode: Text.NoWrap }
                            Mono { value: modelData.address; isSmall: true; color: Theme.dim; Layout.fillWidth: true }
                        }
                        Button { text: "Edit…"; onClicked: window.editWanted("edit", modelData.id) }
                    }
                }
            }
            Row {
                spacing: 8

                Button { text: "Paste Setup Code…"; icon.name: "edit-paste"; onClicked: window.editWanted("paste", "") }
                Button { text: "Add by Hand…"; icon.name: "document-edit"; onClicked: window.editWanted("add", "") }
            }
            Prose { Layout.fillWidth: true; text: "Addresses and tokens of other machines stay in the wallet of this computer." }
        }
    }
}
