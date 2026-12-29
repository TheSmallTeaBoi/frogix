import QtQuick
import "."

/* How far a running install is: a real share while it is known, a wandering
   piece otherwise. */
Rectangle {
    id: track

    required property var job
    readonly property bool known: (job.part ?? -1) >= 0

    visible: job.running === true
    width: parent ? parent.width : 0
    height: 6
    radius: 3
    color: Colors.bg
    clip: true

    Rectangle {
        height: parent.height
        radius: 3
        color: Colors.accent
        width: track.known ? Math.max(6, track.width * track.job.part) : track.width * 0.25
        x: track.known ? 0 : wander.at * (track.width - width)
        Behavior on width { NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.glide } }
    }

    SequentialAnimation {
        id: wander
        property real at: 0
        running: track.visible && !track.known
        loops: Animation.Infinite
        NumberAnimation { target: wander; property: "at"; from: 0; to: 1; duration: 900; easing.type: Easing.InOutSine }
        NumberAnimation { target: wander; property: "at"; from: 1; to: 0; duration: 900; easing.type: Easing.InOutSine }
    }
}
