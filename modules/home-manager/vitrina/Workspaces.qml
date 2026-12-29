import QtQuick
import Quickshell
import Quickshell.Io
import "."
import "workspaceIcon.js" as Icons

/* One screen's workspaces: an icon for what is on each, else its number. The accent pill slides to wherever you are. */
Item {
    id: root

    property var list: []
    property bool interactive: true
    readonly property int at: list.findIndex(w => w.active)

    property var windows: []        // niri's, of every workspace
    signal picked(int idx)

    FileView {
        id: iconsFile
        path: `${Quickshell.env("HOME")}/.config/vitrina/workspace-icons.json`
        blockLoading: true
        printErrors: false
    }

    readonly property var rules: {
        try {
            return Icons.compile(JSON.parse(iconsFile.text()))
        } catch (e) {
            return []
        }
    }

    function glyphOn(id) {
        return Icons.glyph(windows.filter(w => w.workspace_id === id)
            .map(w => ({ app: w.app_id ?? "", title: w.title ?? "" })), rules)
    }

    width: row.width
    height: Colors.barHeight - 6

    Rectangle {
        readonly property Item target: spots.count > 0 && root.at >= 0 ? spots.itemAt(root.at) : null
        x: target ? target.x : 0
        width: target ? target.width : 0
        height: parent.height
        radius: height / 2
        color: Colors.accent

        Glint {}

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
                readonly property string glyph: root.glyphOn(ws.id)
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
                    text: spot.glyph || spot.ws.idx
                    font.family: spot.glyph ? "Maple Mono NF" : Qt.application.font.family
                    font.pixelSize: spot.glyph ? 14 : 13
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
