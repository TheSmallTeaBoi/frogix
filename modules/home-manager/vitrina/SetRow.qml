import QtQuick
import "."

/* One setting: what it is on the left, the control on the right. With `pref`
   it belongs to a frogix option, and a configuration that sets the option
   locks the row. */
Rectangle {
    id: root

    property string icon: ""
    property string title: ""
    property string note: ""
    property bool clickable: false
    property bool current: false       // the one in use, e.g. the connected network
    property var host: null
    property string pref: ""           // e.g. input.mouse.speed
    property string lockName: pref.length > 0 ? "frogix." + pref : ""
    property bool locked: pref.length > 0 && host !== null && host.isLocked(pref)
    default property alias control: slot.data

    readonly property string subtitle: locked ? (lockName.length > 0 ? "Set by " + lockName : "Set in your configuration") : note

    signal clicked()

    width: parent ? parent.width : 0
    height: subtitle.length > 0 ? 54 : 46
    radius: Colors.controlRadius
    color: clickable && hover.containsMouse ? Colors.cardHover : "transparent"
    Behavior on color { ColorAnimation { duration: Motion.quick } }

    MouseArea {
        id: hover
        anchors.fill: parent
        enabled: root.clickable && !root.locked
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
            font.family: root.current ? Look.boldFont : Qt.application.font.family
            font.weight: root.current ? Font.Bold : Font.Normal
            color: Colors.fg
        }

        Text {
            width: parent.width
            visible: root.subtitle.length > 0
            text: root.subtitle
            elide: Text.ElideRight
            font.pixelSize: 12
            color: Colors.muted
        }
    }

    Row {
        id: slot
        anchors.right: lock.left
        anchors.rightMargin: root.locked ? 10 : 0
        anchors.verticalCenter: parent.verticalCenter
        spacing: 8
        enabled: !root.locked
        opacity: root.locked ? 0.45 : 1
    }

    Text {
        id: lock
        anchors.right: parent.right
        anchors.rightMargin: 12
        anchors.verticalCenter: parent.verticalCenter
        width: root.locked ? implicitWidth : 0
        visible: root.locked
        text: "\uf023"
        font.family: "Maple Mono NF"
        font.pixelSize: 13
        color: Colors.muted
    }
}
