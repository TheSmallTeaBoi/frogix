//@ pragma Env QS_NO_RELOAD_POPUP=1

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "."

/* The other end of the login screen's goodbye: the session starts under the
   same plain colour, three balls bounce while the wallpaper and the shell come
   up, then a round hole opens onto the desktop. Runs once, from niri's
   spawn-at-startup, and quits. */
ShellRoot {
    id: root

    property color background: Colors.bg
    property real progress: 0
    property bool waited: false
    property bool ready: false
    readonly property bool opening: waited && ready

    onOpeningChanged: if (opening) open.start()

    // the login screen's colour, which is not quite the shell's
    FileView {
        path: `${Quickshell.env("HOME")}/.cache/wal/colors.json`
        blockLoading: true
        onLoaded: {
            try {
                root.background = JSON.parse(this.text()).special.background
            } catch (e) {
                // the shell's default
            }
        }
    }

    // the shell answers once it has loaded
    Process {
        running: true
        command: ["sh", "-c", "until qs -p \"$1\" ipc show >/dev/null 2>&1; do sleep 0.1; done; sleep 0.4",
                  "sh", Quickshell.shellDir]
        onExited: root.ready = true
    }
    Timer { interval: 900; running: true; onTriggered: root.waited = true }
    // whatever goes wrong, never keep the desktop covered
    Timer { interval: 4000; running: true; onTriggered: root.ready = root.waited = true }
    Timer { interval: 6000; running: true; onTriggered: Qt.quit() }

    NumberAnimation {
        id: open
        target: root
        property: "progress"
        to: 1
        duration: Motion.calm ? Motion.fadeOver : 700
        easing.type: Easing.BezierSpline
        easing.bezierCurve: Motion.sweep
        onFinished: Qt.quit()
    }

    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: over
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
            WlrLayershell.namespace: "vitrina-intro"
            mask: Region {}

            Item {
                id: curtain
                anchors.fill: parent

                Rectangle {
                    anchors.fill: parent
                    color: root.background
                }

                Row {
                    anchors.centerIn: parent
                    spacing: 14
                    opacity: root.opening ? 0 : 1
                    Behavior on opacity { NumberAnimation { duration: Motion.fade } }

                    Repeater {
                        model: [Colors.accent, Colors.second, Colors.third]

                        Rectangle {
                            id: ball
                            required property color modelData
                            required property int index
                            property real hop: 0
                            width: 18
                            height: 18
                            radius: 9
                            color: modelData
                            transform: Translate { y: ball.hop }

                            SequentialAnimation {
                                running: true
                                loops: Animation.Infinite
                                PauseAnimation { duration: ball.index * 90 }
                                NumberAnimation { target: ball; property: "hop"; to: -22; duration: 230; easing.type: Easing.OutQuad }
                                NumberAnimation { target: ball; property: "hop"; to: 0; duration: 270; easing.type: Easing.InQuad }
                                PauseAnimation { duration: 270 - ball.index * 90 }
                            }
                        }
                    }
                }
            }

            Iris {
                anchors.fill: parent
                picture: curtain
                hole: 1
                progress: root.progress
                origin: Qt.point(width / 2, height / 2)
            }
        }
    }
}
