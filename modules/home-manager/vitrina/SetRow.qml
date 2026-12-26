import QtQuick
import "."

/* One setting: what it is on the left, the control on the right. */
Rectangle {
    id: root

    property string icon: ""
    property string title: ""
    property string note: ""
    property bool clickable: false
    property bool current: false       // the one in use, e.g. the connected network
    default property alias control: slot.data

    signal clicked()

    width: parent ? parent.width : 0
    height: note.length > 0 ? 54 : 46
    radius: Colors.controlRadius
    color: clickable && hover.containsMouse ? Colors.cardHover : "transparent"
    Behavior on color { ColorAnimation { duration: Motion.quick } }

    MouseArea {
        id: hover
        anchors.fill: parent
        enabled: root.clickable
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }

    Text {
        id: glyph
        x: 12
        width: root.icon.length > 0 ? 22 : 0
        anchors.verticalCenter: parent.verticalCenter
        text: root.icon
        font.family: "Maple Mono NF"
        font.pixelSize: 15
        color: root.current ? Colors.accent : Colors.muted
    }

    Column {
        anchors.left: glyph.right
        anchors.leftMargin: root.icon.length > 0 ? 8 : 0
        anchors.right: slot.left
        anchors.rightMargin: 12
        anchors.verticalCenter: parent.verticalCenter

        Text {
            width: parent.width
            text: root.title
            elide: Text.ElideRight
            font.pixelSize: 14
            font.weight: root.current ? Font.Bold : Font.Normal
            color: Colors.fg
        }

        Text {
            width: parent.width
            visible: root.note.length > 0
            text: root.note
            elide: Text.ElideRight
            font.pixelSize: 12
            color: Colors.muted
        }
    }

    Row {
        id: slot
        anchors.right: parent.right
        anchors.rightMargin: 12
        anchors.verticalCenter: parent.verticalCenter
        spacing: 8
    }
}
