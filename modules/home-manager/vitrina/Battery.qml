import QtQuick
import Quickshell
import Quickshell.Services.UPower
import "."

/* Charge in the bar, only on machines with a battery. Fills up like the thing
   it shows, and warns before the laptop turns itself off. */
Item {
    id: root

    property var device: UPower.displayDevice
    readonly property bool present: device !== null && device.ready && device.isLaptopBattery
    readonly property real level: present ? Math.max(0, Math.min(1, device.percentage)) : 0
    readonly property bool charging: present && (device.state === UPowerDeviceState.Charging || device.state === UPowerDeviceState.FullyCharged || device.state === UPowerDeviceState.PendingCharge)
    readonly property bool low: !charging && level <= 0.2
    readonly property color tone: low ? Colors.danger : (charging ? Colors.accent : Colors.fg)
    readonly property string remaining: {
        const s = present ? (charging ? device.timeToFull : device.timeToEmpty) : 0
        if (s < 60)
            return ""
        const h = Math.floor(s / 3600), m = Math.floor(s % 3600 / 60)
        return (h > 0 ? h + "h " : "") + m + "m " + (charging ? "to full" : "left")
    }
    // the lowest warning already given; plugging in starts over
    property int warned: 100

    visible: present
    width: present ? row.implicitWidth + 16 : 0
    height: Colors.barHeight
    clip: true
    Behavior on width { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.glide } }

    onLevelChanged: check()
    onChargingChanged: check()

    function check() {
        if (!present)
            return
        if (charging) {
            warned = 100
            return
        }
        const step = [5, 10, 20].find(s => Math.round(level * 100) <= s)
        if (step === undefined || step >= warned)
            return
        warned = step
        Quickshell.execDetached(["notify-send", "-a", "Battery", "-u", step <= 10 ? "critical" : "normal", "-i", "battery-caution",
            step <= 10 ? "Plug in now" : "Battery is getting low", Math.round(level * 100) + "%" + (remaining.length > 0 ? ", about " + remaining : "")])
    }

    Row {
        id: row
        anchors.centerIn: parent
        spacing: 6

        Item {
            anchors.verticalCenter: parent.verticalCenter
            width: 24
            height: 12

            Rectangle {
                width: 21
                height: 12
                radius: 4
                color: Colors.alpha(root.tone, "3d")

                Rectangle {
                    x: 2
                    y: 2
                    width: Math.max(3, 17 * root.level)
                    height: 8
                    radius: 2
                    color: root.tone
                    Behavior on width { NumberAnimation { duration: Motion.move } }
                    Behavior on color { ColorAnimation { duration: Motion.quick } }
                }
            }

            Rectangle {
                x: 22
                y: 4
                width: 2
                height: 4
                radius: 1
                color: Colors.alpha(root.tone, "80")
            }
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: Math.round(root.level * 100) + "%" + (hover.hovered && root.remaining.length > 0 ? "  " + root.remaining : "")
            font.pixelSize: 12
            font.family: Look.boldFont
            font.weight: Font.Bold
            color: root.tone
        }
    }

    HoverHandler {
        id: hover
    }
}
