pragma Singleton

import QtQuick
import Fleety.Core

QtObject {
    readonly property color background: "#0A0C0F"
    readonly property color sidebar: "#16191D"
    readonly property color text: Qt.rgba(0.90, 0.92, 0.94, 1)
    readonly property color dim: Qt.rgba(0.61, 0.65, 0.70, 1)
    readonly property color unlit: Qt.rgba(1, 1, 1, 0.09)
    readonly property color accent: "#5CC8FF"
    readonly property color selection: "#2F74E8"

    readonly property color good: Qt.rgba(0.30, 0.84, 0.51, 1)
    readonly property color caution: Qt.rgba(0.96, 0.80, 0.32, 1)
    readonly property color critical: Qt.rgba(0.98, 0.42, 0.42, 1)

    readonly property color cpu: Qt.rgba(0.36, 0.78, 1.00, 1)
    readonly property color gpu: Qt.rgba(0.62, 0.86, 0.40, 1)
    readonly property color memory: Qt.rgba(0.75, 0.61, 0.97, 1)
    readonly property color disk: Qt.rgba(0.50, 0.67, 1.00, 1)
    readonly property color network: Qt.rgba(0.32, 0.84, 0.77, 1)
    readonly property color upload: Qt.rgba(0.93, 0.56, 0.80, 1)
    readonly property color sensors: Qt.rgba(0.97, 0.63, 0.42, 1)
    readonly property color battery: Qt.rgba(0.92, 0.82, 0.48, 1)
    readonly property color ai: Qt.rgba(0.86, 0.60, 0.95, 1)
    readonly property color processes: Qt.rgba(0.95, 0.53, 0.60, 1)

    readonly property real scale: Settings.textScale
    readonly property string mono: Settings.monoFamily
    readonly property int small: Math.round(11 * scale)
    readonly property int figure: Math.round(12 * scale)
    readonly property int title: Math.round(13 * scale)
    readonly property int target: Math.round(26 * scale)

    function fade(color, opacity) { return Qt.rgba(color.r, color.g, color.b, color.a * opacity) }
    function level(warning) { return warning.isCritical ? critical : caution }
    function batteryColor(battery) {
        if (battery.state !== "discharging") return good
        return battery.percent <= 10 ? critical : battery.percent <= 20 ? caution : good
    }
}
