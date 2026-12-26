import QtQuick
import "."

Column {
    id: root
    required property var host
    property string asking: ""     // network waiting for a password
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
                    onClicked: {
                        if (net.modelData.secured) {
                            root.asking = root.asking === net.modelData.ssid ? "" : net.modelData.ssid
                        } else {
                            root.host.wifiConnect(net.modelData.ssid, "")
                        }
                    }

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

                Item {
                    id: ask
                    readonly property bool open: root.asking === net.modelData.ssid
                    width: parent.width
                    height: open ? 48 : 0
                    clip: true
                    Behavior on height { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.glide } }
                    onOpenChanged: if (open) secret.forceActiveFocus()

                    Rectangle {
                        x: 12
                        width: parent.width - join.width - 32
                        height: 36
                        radius: Colors.controlRadius
                        color: Colors.bg

                        TextInput {
                            id: secret
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            verticalAlignment: TextInput.AlignVCenter
                            clip: true
                            echoMode: TextInput.Password
                            passwordCharacter: "\u25cf"
                            font.pixelSize: 14
                            color: Colors.fg
                            onAccepted: ask.go()
                            Keys.onEscapePressed: root.asking = ""

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: secret.text.length === 0
                                text: "Password (leave empty if saved)"
                                font.pixelSize: 14
                                color: Colors.muted
                            }
                        }
                    }

                    PushButton {
                        id: join
                        anchors.verticalCenter: undefined
                        y: 3
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        primary: true
                        text: "Join"
                        onClicked: ask.go()
                    }

                    function go() {
                        root.host.wifiConnect(net.modelData.ssid, secret.text)
                        secret.text = ""
                        root.asking = ""
                    }
                }
            }
        }
    }
}
