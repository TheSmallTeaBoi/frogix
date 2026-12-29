import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import "."

/* The password prompt for anything that needs admin rights: mounting a disk,
   changing a system service, managing virtual machines. Without one those
   requests are refused and the app rarely says why. Comes out of the bar like
   the launcher, over a dimmed screen. `agent` is a PolkitAgent. */
Scope {
    id: root

    required property var agent
    required property var screen
    readonly property var flow: agent.flow
    property bool asking: agent.isActive && flow !== null
    property bool shown: false
    // stays while the panel slides away, when the request is already gone
    property bool mapped: false
    property string message: ""
    property string account: ""

    onAskingChanged: {
        if (asking) {
            leave.stop()
            message = flow.message
            account = flow.selectedIdentity ? flow.selectedIdentity.displayName : ""
            mapped = true
        } else {
            shown = false
            leave.restart()
        }
    }

    Timer {
        id: leave
        interval: Motion.panel
        onTriggered: root.mapped = false
    }

    Variants {
        // a new window each time: niri only gives the keyboard to those
        model: root.mapped && root.screen ? [root.screen] : []

        PanelWindow {
            id: win
            required property var modelData
            screen: modelData
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            exclusiveZone: -1
            color: "transparent"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "vitrina-password"
            WlrLayershell.keyboardFocus: root.asking ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

            Timer {
                interval: 16
                running: true
                onTriggered: root.shown = root.asking
            }

            Rectangle {
                y: Bar.floating ? 0 : Colors.barHeight
                width: parent.width
                height: parent.height - y
                color: "#000000"
                opacity: root.shown ? 0.45 : 0
                Behavior on opacity { NumberAnimation { duration: Motion.move } }
            }

            MouseArea {
                anchors.fill: parent
            }

            Item {
                y: Bar.floating ? 0 : Colors.barHeight
                width: parent.width
                height: parent.height - y
                clip: true

                RectangularShadow {
                    x: panel.x
                    y: panel.y - parent.y
                    width: panel.width
                    height: panel.height
                    radius: panel.radius
                    offset.y: 10
                    blur: 44
                    color: "#80000000"
                    opacity: root.shown ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: Motion.fade } }
                }
            }

            Rectangle {
                id: panel
                x: (win.width - width) / 2
                y: Bar.top
                width: root.shown ? 440 : (Bar.floating ? Bar.pillWidth : 352)
                height: root.shown ? content.implicitHeight + 48 : Bar.shutHeight
                // shut it covers the clock pill, so it fades to hand it back
                opacity: !Bar.floating || root.shown ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: root.shown ? Motion.quick : Motion.panel; easing.type: Easing.InCubic } }
                radius: Math.min(Colors.panelRadius, height / 2)
                topLeftRadius: Bar.floating ? radius : 0
                topRightRadius: Bar.floating ? radius : 0
                visible: height > 0.5 && opacity > 0.01
                color: Colors.bg
                clip: true

                Behavior on width { NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: root.shown ? Motion.swell : Motion.glide } }
                Behavior on height { NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: root.shown ? Motion.swell : Motion.glide } }

                Column {
                    id: content
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 24
                    width: 392
                    spacing: 16
                    opacity: root.shown ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: Motion.fade } }

                    Row {
                        width: parent.width
                        spacing: 14

                        Rectangle {
                            id: badge
                            width: 44
                            height: 44
                            radius: 22
                            color: Colors.accent

                            Text {
                                anchors.centerIn: parent
                                text: "\uf023"
                                font.family: "Maple Mono NF"
                                font.pixelSize: 19
                                color: Colors.accentText
                            }
                        }

                        Column {
                            width: parent.width - badge.width - parent.spacing
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 3

                            Text {
                                text: "Password needed"
                                font.pixelSize: 18
                                font.family: Look.boldFont
                                font.weight: Font.Bold
                                color: Colors.fg
                            }

                            Text {
                                width: parent.width
                                text: root.message
                                wrapMode: Text.Wrap
                                font.pixelSize: 13
                                color: Colors.muted
                            }
                        }
                    }

                    Rectangle {
                        id: field
                        width: parent.width
                        height: 42
                        radius: Colors.controlRadius
                        color: Colors.card

                        SequentialAnimation {
                            id: shake
                            NumberAnimation { target: field; property: "x"; to: -9; duration: 45 }
                            NumberAnimation { target: field; property: "x"; to: 9; duration: 70 }
                            NumberAnimation { target: field; property: "x"; to: -5; duration: 60 }
                            NumberAnimation { target: field; property: "x"; to: 0; duration: 60 }
                        }

                        TextInput {
                            id: input
                            anchors.fill: parent
                            anchors.leftMargin: 14
                            anchors.rightMargin: 14
                            verticalAlignment: TextInput.AlignVCenter
                            clip: true
                            focus: true
                            // checking takes a moment, longer after a wrong one
                            readonly property bool ready: root.flow !== null && root.flow.isResponseRequired
                            readOnly: !ready
                            opacity: ready ? 1 : 0.5
                            echoMode: root.flow && root.flow.responseVisible ? TextInput.Normal : TextInput.Password
                            passwordCharacter: "\u25cf"
                            font.pixelSize: 14
                            color: Colors.fg
                            selectionColor: Colors.accent
                            selectedTextColor: Colors.accentText
                            Component.onCompleted: forceActiveFocus()
                            onAccepted: root.submit(input)
                            Keys.onEscapePressed: root.cancel()

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: input.text.length === 0
                                text: root.account.length > 0 ? "Password for " + root.account : "Password"
                                font.pixelSize: 14
                                color: Colors.muted
                            }
                        }
                    }

                    Text {
                        width: parent.width
                        visible: text.length > 0
                        text: {
                            if (!root.flow)
                                return ""
                            if (root.flow.supplementaryMessage.length > 0)
                                return root.flow.supplementaryMessage
                            return root.flow.failed ? "That password didn't work. Try again." : ""
                        }
                        wrapMode: Text.Wrap
                        font.pixelSize: 13
                        color: root.flow && (root.flow.failed || root.flow.supplementaryIsError) ? Colors.danger : Colors.muted
                    }

                    Row {
                        spacing: 8

                        Repeater {
                            model: [{ label: "Cancel", go: false }, { label: "Allow", go: true }]

                            Rectangle {
                                id: button
                                required property var modelData
                                width: (content.width - 8) / 2
                                height: 40
                                radius: Colors.controlRadius
                                color: modelData.go ? (press.containsMouse ? Qt.lighter(Colors.accent, 1.08) : Colors.accent) : (press.containsMouse ? Colors.cardHover : Colors.card)
                                scale: press.pressed ? 0.95 : 1
                                Behavior on color { ColorAnimation { duration: Motion.quick } }
                                Behavior on scale { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop } }

                                Text {
                                    anchors.centerIn: parent
                                    text: button.modelData.label
                                    font.pixelSize: 14
                                    font.family: Look.boldFont
                                    font.weight: Font.Bold
                                    color: button.modelData.go ? Colors.accentText : Colors.fg
                                }

                                MouseArea {
                                    id: press
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: button.modelData.go ? root.submit(input) : root.cancel()
                                }
                            }
                        }
                    }
                }
            }

            Connections {
                target: root.flow
                function onAuthenticationFailed() {
                    input.clear()
                    shake.restart()
                }
            }

            Fillet {
                anchors.right: panel.left
                y: Colors.barHeight
                size: Bar.floating ? 0 : Math.min(Colors.panelRadius, panel.height)
            }

            Fillet {
                atLeft: true
                anchors.left: panel.right
                y: Colors.barHeight
                size: Bar.floating ? 0 : Math.min(Colors.panelRadius, panel.height)
            }
        }
    }

    function submit(input) {
        if (flow && flow.isResponseRequired && input.text.length > 0) {
            flow.submit(input.text)
            input.clear()
        }
    }

    function cancel() {
        if (flow)
            flow.cancelAuthenticationRequest()
    }
}
