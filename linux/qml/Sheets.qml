import QtQuick
import QtQuick.Controls
import Fleety.Core

Item {
    id: sheets

    readonly property var info: Fleet.sheetInfo

    component Line: Item {
        property string label
        property string value
        property bool isMono: false

        width: parent.width
        height: Math.round(24 * Theme.scale)

        Prose { text: parent.label; color: Theme.text; anchors.verticalCenter: parent.verticalCenter }
        Text {
            text: parent.value
            textFormat: Text.PlainText
            color: Theme.dim
            elide: Text.ElideMiddle
            horizontalAlignment: Text.AlignRight
            width: parent.width - 90
            font { pixelSize: Theme.figure; family: parent.isMono ? Theme.mono : Application.font.family }
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
        }
    }

    Loader {
        active: Fleet.sheet === "paste"
        sourceComponent: Sheet {
            title: "Paste setup code"

            function read(text) { problem.text = Fleet.readLink(text) }

            Prose { width: parent.width; color: Theme.text; text: "Run this on the machine, then copy the line it prints:" }
            CommandText {}
            TextArea {
                id: code
                width: parent.width
                height: 76
                wrapMode: TextEdit.WrapAnywhere
                placeholderText: "fleety://pair?…"
                font { family: Theme.mono; pixelSize: Theme.figure }
                focus: true
                Accessible.name: "Setup code"
                onTextChanged: problem.text = ""
                Component.onCompleted: forceActiveFocus()
                Keys.onReturnPressed: if (text.trim()) read(text)
                Keys.onEnterPressed: if (text.trim()) read(text)
            }
            Prose { id: problem; visible: text !== ""; width: parent.width; color: Theme.critical }
            Prose { width: parent.width; text: "A setup code works once, for 10 minutes." }

            footer: DialogButtonBox {
                Button {
                    text: "Paste"
                    icon.name: "edit-paste"
                    DialogButtonBox.buttonRole: DialogButtonBox.ActionRole
                    onClicked: {
                        code.clear()
                        code.paste()
                        const found = Fleet.readLink(code.text)
                        problem.text = found
                    }
                }
                Button { text: "Cancel"; DialogButtonBox.buttonRole: DialogButtonBox.RejectRole }
                Button { text: "Continue"; enabled: code.text.trim() !== ""; highlighted: true; DialogButtonBox.buttonRole: DialogButtonBox.ActionRole; onClicked: read(code.text) }
            }
        }
    }

    Loader {
        active: Fleet.sheet === "pair" && Fleet.pairing !== null
        sourceComponent: Sheet {
            id: pair

            readonly property var pairing: Fleet.pairing
            readonly property bool hasFailed: pairing?.phase === "failed"
            readonly property bool isOver: hasFailed && !pairing.canTryAgain
            readonly property string existing: sheets.info.existing ?? ""

            title: isOver ? "Not paired" : existing ? "Update this machine?" : "Add this machine?"
            isLocked: pairing?.phase === "working"

            Column {
                visible: pair.hasFailed
                width: parent.width
                spacing: 6

                Prose { width: parent.width; color: Theme.critical; font { pixelSize: Theme.title; weight: Font.DemiBold } text: pair.pairing?.problemTitle ?? "" }
                Prose { width: parent.width; color: Theme.text; text: pair.pairing?.problemText ?? "" }
                Prose { visible: !!pair.pairing?.needsNewCode; color: Theme.text; text: "For a new code, run this on the machine:" }
                CommandText { visible: !!pair.pairing?.needsNewCode }
            }
            Line { label: "Name"; value: pair.existing || (pair.pairing?.name ?? "") }
            Line { label: "Address"; value: pair.pairing?.address ?? ""; isMono: true }
            Prose {
                visible: !pair.isOver
                width: parent.width
                color: pair.existing ? Theme.caution : Theme.dim
                text: pair.existing ? "This address is already saved as " + pair.existing + ". Only its token will be replaced."
                                    : "Add this machine only if you asked for the setup code yourself."
            }

            footer: DialogButtonBox {
                Button { text: "Cancel"; DialogButtonBox.buttonRole: DialogButtonBox.RejectRole }
                Button {
                    visible: pair.isOver
                    text: "Paste new setup code"
                    DialogButtonBox.buttonRole: DialogButtonBox.ActionRole
                    onClicked: Fleet.showSheet("paste")
                }
                Button {
                    visible: !pair.isOver
                    highlighted: true
                    enabled: pair.pairing?.phase === "ready" || (!!pair.pairing?.canTryAgain && pair.pairing.secondsLeft === 0)
                    text: pair.pairing?.phase === "working" ? "Pairing"
                        : pair.pairing?.canTryAgain ? (pair.pairing.secondsLeft > 0 ? "Try again in " + pair.pairing.secondsLeft + " s" : "Try again")
                        : pair.existing ? "Update machine" : "Add machine"
                    DialogButtonBox.buttonRole: DialogButtonBox.ActionRole
                    onClicked: pair.pairing.start()
                }
            }
        }
    }

    Loader {
        active: Fleet.sheet === "link"
        sourceComponent: Sheet {
            readonly property string existing: sheets.info.existing ?? ""

            title: existing ? "Replace this machine?" : "Add this machine?"

            Line { label: "Name"; value: sheets.info.name ?? "" }
            Line { label: "Address"; value: sheets.info.address ?? ""; isMono: true }
            Line { label: "Token"; value: "included" }
            Prose {
                width: parent.width
                color: existing ? Theme.caution : Theme.dim
                text: existing ? "This address is already saved as " + existing + ". Its name and token will be replaced."
                               : "Add this machine only if you made the setup code yourself."
            }

            footer: DialogButtonBox {
                Button { text: "Cancel"; DialogButtonBox.buttonRole: DialogButtonBox.RejectRole }
                Button { text: existing ? "Replace machine" : "Add machine"; highlighted: true; DialogButtonBox.buttonRole: DialogButtonBox.ActionRole; onClicked: Fleet.acceptLink() }
            }
        }
    }

    Loader {
        active: Fleet.sheet === "badLink"
        sourceComponent: Sheet {
            title: "Link not used"

            Prose { width: parent.width; color: Theme.text; text: (sheets.info.text ?? "") + " Nothing was changed." }

            footer: DialogButtonBox { Button { text: "Close"; DialogButtonBox.buttonRole: DialogButtonBox.RejectRole } }
        }
    }

    Loader {
        active: Fleet.sheet === "setup"
        sourceComponent: SetupSheet {}
    }

    Loader {
        active: Fleet.sheet === "add" || Fleet.sheet === "edit"
        sourceComponent: MachineForm {}
    }
}
