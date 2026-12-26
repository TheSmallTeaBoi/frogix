import QtQuick
import "."

/* One screen's workspaces: the icon of a named one, the number of the rest.
   The accent pill slides to wherever you are. */
Item {
    id: root

    property var list: []
    property bool interactive: true
    readonly property int at: list.findIndex(w => w.active)

    signal picked(int idx)

    width: row.width
    height: Colors.barHeight - 6

    Rectangle {
        readonly property Item target: spots.count > 0 && root.at >= 0 ? spots.itemAt(root.at) : null
        x: target ? target.x : 0
        width: target ? target.width : 0
        height: parent.height
        radius: height / 2
        color: Colors.accent

        Behavior on x { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.swell } }
        Behavior on width { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.swell } }
    }

    Row {
        id: row
        height: parent.height
        spacing: 2

        Repeater {
            id: spots
            model: root.list.length

            delegate: Item {
                id: spot
                required property int index
                readonly property var ws: root.list[index] ?? ({ active: false, urgent: false, idx: 0, name: "" })
                readonly property bool urgent: ws.urgent && !ws.active
                width: Math.max(ws.active ? 38 : 24, label.implicitWidth + 12)
                height: parent.height

                Behavior on width { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.swell } }

                Rectangle {
                    anchors.fill: parent
                    radius: height / 2
                    color: !spot.ws.active && hover.containsMouse ? Colors.card : "transparent"
                    Behavior on color { ColorAnimation { duration: Motion.quick } }
                }

                Text {
                    id: label
                    anchors.centerIn: parent
                    text: spot.ws.name || spot.ws.idx
                    font.family: spot.ws.name ? "Maple Mono NF" : Qt.application.font.family
                    font.pixelSize: spot.ws.name ? 14 : 13
                    font.weight: Font.ExtraBold
                    color: spot.ws.active ? Colors.accentText : (spot.urgent ? Colors.danger : (hover.containsMouse ? Colors.fg : Colors.muted))
                    scale: hover.pressed ? 0.8 : 1

                    Behavior on color { ColorAnimation { duration: Motion.quick } }
                    Behavior on scale { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop } }

                    // runs to its end, so it never stops half faded
                    SequentialAnimation on opacity {
                        running: spot.urgent
                        loops: Animation.Infinite
                        alwaysRunToEnd: true
                        NumberAnimation { to: 0.35; duration: 600; easing.type: Easing.InOutSine }
                        NumberAnimation { to: 1; duration: 600; easing.type: Easing.InOutSine }
                    }
                }

                MouseArea {
                    id: hover
                    anchors.fill: parent
                    enabled: root.interactive
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.picked(spot.ws.idx)
                }
            }
        }
    }
}
