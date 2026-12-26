import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Fleety.Core

Sheet {
    id: form

    property string machineID
    property bool isTesting: false
    property bool hasPassed: false
    property string outcome
    readonly property bool isNew: machineID === ""
    readonly property string addressProblem: Fleet.addressProblem(address.text)
    readonly property bool isValid: addressProblem === "" && Fleet.isValidToken(token.text)

    function resetTest() {
        Fleet.stopTest()
        isTesting = false
        outcome = ""
    }

    title: isNew ? "Add machine" : "Edit machine"
    Component.onCompleted: {
        machineID = Fleet.sheet === "edit" ? Fleet.sheetInfo.machine : ""
        const values = Fleet.formValues(machineID)
        name.text = values.name
        address.text = values.address
        token.text = values.token
        outcome = ""
        name.forceActiveFocus()
    }

    Connections {
        target: Fleet

        function onFormSaved(saved) {
            if (saved) Fleet.closeSheet()
            else { form.hasPassed = false; form.outcome = "Not saved. The change could not be saved to the wallet." }
        }
        function onFormTested(passed, text) {
            form.isTesting = false
            form.hasPassed = passed
            form.outcome = text
        }
    }

    GridLayout {
        width: parent.width
        columns: 2
        columnSpacing: 12
        rowSpacing: 8

        Prose { text: "Name"; color: Theme.text }
        TextField { id: name; Layout.fillWidth: true; placeholderText: "Optional"; Accessible.name: "Name" }
        Prose { text: "Address"; color: Theme.text }
        TextField {
            id: address
            Layout.fillWidth: true
            placeholderText: "100.x.y.z"
            font.family: Theme.mono
            Accessible.name: "Address"
            onTextChanged: form.resetTest()
        }
        Item {}
        Prose {
            Layout.fillWidth: true
            color: address.text && form.addressProblem ? Theme.critical : Theme.dim
            text: address.text && form.addressProblem ? form.addressProblem : "Tailscale IP or MagicDNS name. Add :port if it is not 9977."
        }
        Prose { text: "Token"; color: Theme.text }
        RowLayout {
            TextField {
                id: token
                Layout.fillWidth: true
                echoMode: reveal.checked ? TextInput.Normal : TextInput.Password
                font.family: Theme.mono
                inputMethodHints: Qt.ImhSensitiveData | Qt.ImhNoPredictiveText
                Accessible.name: "Token"
                onTextChanged: form.resetTest()
            }
            ToolButton { id: reveal; checkable: true; icon.name: checked ? "password-show-off" : "password-show-on"; Accessible.name: checked ? "Hide token" : "Show token" }
        }
        Item { visible: tokenNote.visible }
        Prose { id: tokenNote; visible: token.text !== "" && !Fleet.isValidToken(token.text); Layout.fillWidth: true; color: Theme.critical; text: "A token has no spaces or special letters." }
    }
    Row {
        spacing: 10

        Button {
            text: "Test connection"
            enabled: form.isValid && !form.isTesting
            onClicked: {
                form.resetTest()
                form.isTesting = true
                Fleet.testForm(address.text, token.text)
            }
        }
        BusyIndicator { visible: form.isTesting; height: 26; width: 26 }
    }
    Prose { visible: form.outcome !== ""; width: parent.width; color: form.hasPassed ? Theme.good : Theme.critical; text: form.outcome }

    footer: DialogButtonBox {
        Button { visible: !form.isNew; text: "Delete…"; icon.name: "edit-delete"; DialogButtonBox.buttonRole: DialogButtonBox.ResetRole; onClicked: confirm.open() }
        Button { text: "Cancel"; DialogButtonBox.buttonRole: DialogButtonBox.RejectRole }
        Button {
            text: "Save"
            highlighted: true
            enabled: form.isValid
            DialogButtonBox.buttonRole: DialogButtonBox.ActionRole
            onClicked: Fleet.saveForm(form.machineID, name.text, address.text, token.text)
        }
    }

    RemoveDialog {
        id: confirm
        machineID: form.machineID
        name: name.text
        onAccepted: Fleet.closeSheet()
    }
}
