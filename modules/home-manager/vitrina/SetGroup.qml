import QtQuick
import "."

/* A titled block of rows in the Settings window. */
Column {
    id: root

    property string title: ""
    property string note: ""
    default property alias rows: inner.data

    width: parent ? parent.width : 0
    spacing: 8

    Text {
        x: 4
        visible: root.title.length > 0
        text: root.title
        font.pixelSize: 14
        font.family: Look.boldFont
        font.weight: Font.Bold
        color: Colors.fg
    }

    Rectangle {
        width: parent.width
        height: inner.implicitHeight + 12
        radius: Colors.cardRadius
        color: Colors.card

        Column {
            id: inner
            x: 6
            y: 6
            width: parent.width - 12
        }
    }

    Text {
        x: 4
        width: parent.width - 8
        visible: root.note.length > 0
        text: root.note
        wrapMode: Text.Wrap
        font.pixelSize: 12
        color: Colors.muted
    }
}
