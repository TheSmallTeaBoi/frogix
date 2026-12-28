import QtQuick
import "."

/* Something that drops in with a bounce when `here`, and hops back out when
   not. The delay staggers neighbours. */
Item {
    id: root

    property bool here: false
    property bool animate: true
    property int delay: 0
    property real travel: -60
    property list<real> curve: Motion.swell
    property real p: here ? 1 : 0

    default property alias content: body.data

    implicitWidth: body.childrenRect.width
    implicitHeight: body.childrenRect.height

    Behavior on p {
        enabled: root.animate
        SequentialAnimation {
            PauseAnimation { duration: Motion.calm ? 0 : root.delay }
            NumberAnimation {
                duration: Motion.calm ? Motion.fade : Motion.panel
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.curve
            }
        }
    }

    Item {
        id: body
        anchors.fill: parent
        opacity: Math.max(0, Math.min(1, root.p))
        scale: Motion.calm ? 1 : 0.4 + 0.6 * root.p
        transform: Translate { y: Motion.calm ? 0 : (1 - root.p) * root.travel }
    }
}
