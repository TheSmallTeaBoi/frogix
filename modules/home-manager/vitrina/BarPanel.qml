import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import "."

/* A dialog that comes out of the bar over a dimmed screen and takes the
   keyboard. The child item is what goes on the panel. `mapped` keeps the window
   up while it slides away, `asking` is whether it still wants an answer. */
Scope {
    id: root

    required property var screen
    required property bool mapped
    required property bool asking
    required property string name
    default required property Component body
    signal outside()

    Variants {
        // a new window each time: niri only gives the keyboard to those
        model: root.mapped && root.screen ? [root.screen] : []

        PanelWindow {
            id: win
            required property var modelData
            property bool ready: false
            readonly property bool shown: ready && root.asking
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
            WlrLayershell.namespace: root.name
            WlrLayershell.keyboardFocus: root.asking ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

            // a frame shut first, or there is nothing to open from
            Timer {
                interval: 16
                running: true
                onTriggered: win.ready = true
            }

            Rectangle {
                y: Bar.floating ? 0 : Colors.barHeight
                width: parent.width
                height: parent.height - y
                color: "#000000"
                opacity: win.shown ? 0.45 : 0
                Behavior on opacity { NumberAnimation { duration: Motion.move } }
            }

            MouseArea {
                anchors.fill: parent
                onClicked: root.outside()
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
                    opacity: win.shown ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: Motion.fade } }
                }
            }

            Rectangle {
                id: panel
                x: (win.width - width) / 2
                y: Bar.top
                width: win.shown ? 440 : (Bar.floating ? Bar.pillWidth : 352)
                height: win.shown ? content.implicitHeight + 48 : Bar.shutHeight
                // shut it covers the clock pill, so it fades to hand it back
                opacity: !Bar.floating || win.shown ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: win.shown ? Motion.quick : Motion.panel; easing.type: Easing.InCubic } }
                radius: Math.min(Colors.panelRadius, height / 2)
                topLeftRadius: Bar.floating ? radius : 0
                topRightRadius: Bar.floating ? radius : 0
                visible: height > 0.5 && opacity > 0.01
                color: Colors.bg
                clip: true

                Behavior on width { NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: win.shown ? Motion.swell : Motion.glide } }
                Behavior on height { NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: win.shown ? Motion.swell : Motion.glide } }

                // clicks on the panel are not clicks outside it
                MouseArea {
                    anchors.fill: parent
                }

                Loader {
                    id: content
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 24
                    width: 392
                    sourceComponent: root.body
                    opacity: win.shown ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: Motion.fade } }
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
}
