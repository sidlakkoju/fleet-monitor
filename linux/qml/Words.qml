pragma Singleton

import QtQuick

QtObject {
    function batteryState(state) {
        return { charging: "charging", discharging: "on battery", full: "full", ac: "plugged in" }[state] ?? state
    }
}
