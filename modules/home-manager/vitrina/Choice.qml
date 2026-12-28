import QtQuick
import "."

/* Pick one of a few. The accent slides to the choice. */
Rectangle {
    id: root

    property var options: []          // [{ key, label }]
    property var value
    property int cell: 84
    signal chosen(var key, var item, var mouse)

    readonly property int at: options.findIndex(o => o.key === value)

    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
    width: options.length * cell + 6
    height: 32
    radius: Math.min(Colors.controlRadius, 16)
    color: Colors.bg

    Rectangle {
        visible: root.at >= 0
        x: 3 + Math.max(0, root.at) * root.cell
        y: 3
        width: root.cell
        height: 26
        radius: Math.max(0, root.radius - 3)
        color: Colors.selected
        Behavior on x { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.swell } }
    }

    Row {
        x: 3
        y: 3

        Repeater {
            model: root.options

            Item {
                id: option
                required property var modelData
                required property int index
                width: root.cell
                height: 26

                Text {
                    anchors.centerIn: parent
                    text: option.modelData.label
                    font.pixelSize: 13
                    font.family: option.index === root.at ? Look.boldFont : Qt.application.font.family
                    font.weight: option.index === root.at ? Font.Bold : Font.Normal
                    color: option.index === root.at ? Colors.selectedText : (hover.containsMouse ? Colors.fg : Colors.muted)
                    Behavior on color { ColorAnimation { duration: Motion.quick } }
                }

                MouseArea {
                    id: hover
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: (mouse) => root.chosen(option.modelData.key, hover, mouse)
                }
            }
        }
    }
}
