import QtQuick
import "."

/* Unified interactive slider used across Vitrina (output volume, mic volume,
   per-app audio mixer, and display brightness). Supports press/drag and scroll
   wheel stepping. */
Item {
    id: root

    property real value: 0
    property bool muted: false
    property real step: 0.05
    property int trackHeight: 14
    property color accentColor: Colors.accent

    property bool wheel: true          // off where the wheel scrolls the page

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
        // turned but not yet used: a high resolution wheel reports small parts
        // of a notch, and each fifth of one moves a fifth of a step
        property real turned: 0

        enabled: root.wheel
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onWheel: (event) => {
            turned += event.angleDelta.y
            const parts = Math.trunc(turned / 24)
            turned -= parts * 24
            if (parts !== 0)
                root.moved(Math.max(0, Math.min(1, root.clamped + parts * root.step / 5)))
            event.accepted = true
        }
    }
}
