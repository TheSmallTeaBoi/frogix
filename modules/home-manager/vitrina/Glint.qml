import QtQuick
import "."

/* The idle mark of whatever is selected: a light crossing it once a beat.
   Put it inside the pill. Vesktop and the GTK stylesheets draw the same. */
Item {
    anchors.fill: parent

    Rectangle {
        id: light
        property real at: 0
        x: 2 + at * (parent.width - width - 4)
        y: 2
        width: parent.width * 0.55
        height: Math.max(0, parent.height - 4)
        radius: Math.min(Colors.controlRadius, height / 2)
        opacity: Math.sin(at * Math.PI)
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "transparent" }
            GradientStop { position: 0.5; color: Qt.rgba(1, 1, 1, 0.45) }
            GradientStop { position: 1; color: "transparent" }
        }
    }

    NumberAnimation {
        id: sweep
        target: light
        property: "at"
        from: 0
        to: 1
        duration: 1100
        easing.type: Easing.InOutSine
    }

    Connections {
        target: Motion
        function onBeat() { sweep.restart() }
    }
}
