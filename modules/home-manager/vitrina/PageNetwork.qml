import QtQuick
import "."

Column {
    id: root
    required property var host
    readonly property bool wired: /^(en|eth)/.test(host.connDev)

    spacing: 20

    Timer {
        interval: 6000
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: root.host.refreshNetwork()
    }

    SetGroup {
        SetRow {
            icon: root.wired ? "\uf0e8" : "\uf1eb"
            current: root.host.connAddr.length > 0
            title: root.host.connAddr.length === 0 ? "Not connected" : (root.wired ? "Connected by cable" : "Connected to " + (root.host.wifiSsid || "Wi-Fi"))
            note: root.host.connAddr.length > 0 ? "Address " + root.host.connAddr : ""
        }

        SetRow {
            visible: root.host.tsIp.length > 0
            icon: "\uf023"
            title: "Tailscale"
            note: "Address " + root.host.tsIp
        }
    }

    SetGroup {
        visible: root.host.wifiDev.length > 0
        title: "Wi-Fi"

        SetRow {
            title: "Wi-Fi"

            Toggle {
                on: root.host.wifiOn
                onToggled: root.host.toggleWifiRadio()
            }
        }

        SetRow {
            visible: root.host.wifiOn && root.host.wifiNets.length === 0
            title: "Looking for networks"
        }

        Repeater {
            model: root.host.wifiOn ? root.host.wifiNets : []

            Column {
                id: net
                required property var modelData
                width: parent.width

                SetRow {
                    icon: "\uf1eb"
                    current: net.modelData.connected
                    title: net.modelData.ssid
                    note: net.modelData.connected ? "Connected" : ""
                    clickable: !net.modelData.connected
                    onClicked: root.host.wifiConnect(net.modelData.ssid)

                    Text {
                        visible: net.modelData.secured && !net.modelData.connected
                        anchors.verticalCenter: parent.verticalCenter
                        text: "\uf023"
                        font.family: "Maple Mono NF"
                        font.pixelSize: 12
                        color: Colors.muted
                    }

                    PushButton {
                        visible: net.modelData.connected
                        text: "Disconnect"
                        onClicked: root.host.wifiDisconnect()
                    }
                }
            }
        }
    }
}
