import QtQuick
import org.kde.kirigami as Kirigami

Kirigami.Icon {
    property string name
    property real size: Theme.title + 1

    source: name
    isMask: true
    color: Theme.text
    implicitWidth: size
    implicitHeight: size
}
