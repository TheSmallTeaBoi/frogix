import QtQuick
import "."

/* On or off. The knob stretches towards where it is going. */
Rectangle {
    id: root

    property bool on: false
    signal toggled()

    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
    width: 44
    height: 26
    radius: 13
    color: on ? Colors.accent : Colors.border
    Behavior on color { ColorAnimation { duration: Motion.quick } }

    Rectangle {
        y: 4
        x: root.on ? parent.width - width - 4 : 4
        width: press.pressed ? 23 : 18
        height: 18
        radius: 9
        color: root.on ? Colors.accentText : (Colors.bg.hslLightness > 0.5 ? Colors.card : Colors.fg)
        Behavior on color { ColorAnimation { duration: Motion.quick } }
        Behavior on x { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.swell } }
        Behavior on width { NumberAnimation { duration: Motion.quick } }
    }

    MouseArea {
        id: press
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: root.toggled()
    }
}
