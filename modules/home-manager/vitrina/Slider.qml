import QtQuick
import "."

/* Unified interactive slider used across Vitrina (output volume, mic volume,
   per-app audio mixer, and display brightness). Supports press/drag, scroll
   wheel stepping, and a hover/drag thumb handle. */
Item {
    id: root

    property real value: 0
    property bool muted: false
    property real step: 0.05
    property int trackHeight: 14
    property color accentColor: Colors.accent

    signal moved(real newValue)

    implicitHeight: Math.max(18, trackHeight + 12)

    readonly property real clamped: Math.max(0, Math.min(1, value))
    readonly property color activeColor: muted ? Colors.muted : accentColor

    function emitAt(mx) {
        if (width <= 0)
            return
        root.moved(Math.max(0, Math.min(1, mx / width)))
    }

    Rectangle {
        id: track
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        height: root.trackHeight
        radius: height / 2
        color: Colors.cardHover

        Rectangle {
            id: fill
            width: Math.round(parent.width * root.clamped)
            height: parent.height
            radius: parent.radius
            color: root.activeColor

            Behavior on width {
                enabled: !mouse.pressed
                NumberAnimation {
                    duration: 100
                    easing.type: Easing.OutCubic
                }
            }

            Behavior on color {
                ColorAnimation { duration: Motion.quick }
            }
        }

        Rectangle {
            id: thumb
            width: 4
            height: 22
            radius: 2
            anchors.verticalCenter: parent.verticalCenter
            x: Math.max(0, Math.min(parent.width - width, fill.width - width / 2))
            color: Colors.fg
            scale: mouse.pressed ? 1.25 : (mouse.containsMouse ? 1 : 0.8)

            Behavior on scale {
                NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.swell }
            }

            Behavior on opacity {
                NumberAnimation { duration: Motion.fade }
            }
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        preventStealing: true
        cursorShape: Qt.PointingHandCursor
        onPressed: (ev) => root.emitAt(ev.x)
        onPositionChanged: (ev) => {
            if (pressed)
                root.emitAt(ev.x)
        }
    }

    WheelHandler {
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onWheel: (event) => {
            if (event.angleDelta.y === 0)
                return
            const delta = event.angleDelta.y > 0 ? root.step : -root.step
            root.moved(Math.max(0, Math.min(1, root.clamped + delta)))
            event.accepted = true
        }
    }
}
