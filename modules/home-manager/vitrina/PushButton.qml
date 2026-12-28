import QtQuick
import "."

Rectangle {
    id: root

    property string text: ""
    property bool primary: false
    signal clicked(var item, var mouse)

    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
    width: label.implicitWidth + 28
    height: 30
    radius: Math.min(Colors.controlRadius, 15)
    color: primary ? (hover.containsMouse ? Qt.lighter(Colors.accent, 1.08) : Colors.accent) : (hover.containsMouse ? Colors.border : Colors.cardHover)
    opacity: enabled ? 1 : 0.5
    scale: hover.pressed ? 0.94 : 1
    Behavior on color { ColorAnimation { duration: Motion.quick } }
    Behavior on scale { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop } }

    Text {
        id: label
        anchors.centerIn: parent
        text: root.text
        font.pixelSize: 13
        font.family: Look.boldFont
        font.weight: Font.Bold
        color: root.primary ? Colors.accentText : Colors.fg
    }

    MouseArea {
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: (mouse) => root.clicked(hover, mouse)
    }
}
