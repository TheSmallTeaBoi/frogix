import QtQuick
import Quickshell.Bluetooth
import "."

Column {
    id: root
    required property var host
    readonly property var adapter: Bluetooth.defaultAdapter
    readonly property var all: adapter ? adapter.devices.values : []
    readonly property var mine: all.filter(d => d.paired || d.bonded).sort((a, b) => b.connected - a.connected || a.name.localeCompare(b.name))
    // nameless ones are neighbours' gadgets nobody can identify
    readonly property var nearby: all.filter(d => !d.paired && !d.bonded && d.deviceName.length > 0)

    spacing: 20

    // only searches while someone is looking
    Component.onCompleted: search(true)
    Component.onDestruction: search(false)
    onAdapterChanged: search(true)

    function search(on) {
        if (adapter && adapter.enabled)
            adapter.discovering = on
    }

    SetGroup {
        SetRow {
            title: root.adapter ? "Bluetooth" : "This computer has no Bluetooth"

            Toggle {
                visible: root.adapter !== null
                on: root.adapter !== null && root.adapter.enabled
                onToggled: {
                    root.adapter.enabled = !root.adapter.enabled
                    later.restart()
                }
            }
        }
    }

    Timer {
        id: later
        interval: 800
        onTriggered: root.search(true)
    }

    SetGroup {
        visible: root.mine.length > 0
        title: "Your devices"

        Repeater {
            model: root.mine

            SetRow {
                id: device
                required property var modelData
                icon: "\uf293"
                current: modelData.connected
                title: modelData.name
                note: modelData.connected ? "Connected" + (modelData.batteryAvailable ? ", battery " + Math.round(modelData.battery * 100) + "%" : "") : ""

                PushButton {
                    visible: !device.modelData.connected
                    text: "Forget"
                    onClicked: device.modelData.forget()
                }

                PushButton {
                    primary: !device.modelData.connected
                    text: device.modelData.connected ? "Disconnect" : "Connect"
                    onClicked: device.modelData.connected ? device.modelData.disconnect() : device.modelData.connect()
                }
            }
        }
    }

    SetGroup {
        visible: root.adapter !== null && root.adapter.enabled
        title: "Nearby"
        note: "Put the new device in pairing mode and it shows up here."

        SetRow {
            visible: root.nearby.length === 0
            title: "Looking for devices"
        }

        Repeater {
            model: root.nearby

            SetRow {
                id: found
                required property var modelData
                icon: "\uf293"
                title: modelData.name

                PushButton {
                    primary: true
                    enabled: !found.modelData.pairing
                    text: found.modelData.pairing ? "Pairing" : "Pair"
                    onClicked: {
                        found.modelData.trusted = true
                        found.modelData.pair()
                    }
                }
            }
        }
    }
}
