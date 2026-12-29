import QtQuick
import "."

/* A list, one removable tag for each entry and a field that adds one. */
Column {
    id: root

    property var items: []
    property string source: ""         // what ConfigSuggest offers
    property string placeholder: "Add one and press Return"
    signal edited(var items)

    spacing: 8

    Flow {
        width: parent.width
        spacing: 6
        visible: root.items.length > 0

        Repeater {
            model: root.items

            Rectangle {
                id: tag
                required property string modelData
                required property int index
                width: Math.min(label.implicitWidth + 42, parent.width)
                height: 28
                radius: Math.min(Colors.controlRadius, 14)
                color: Colors.cardHover

                Text {
                    id: label
                    x: 12
                    width: parent.width - 42
                    anchors.verticalCenter: parent.verticalCenter
                    text: tag.modelData
                    elide: Text.ElideMiddle
                    font.pixelSize: 13
                    color: Colors.fg
                }

                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: "\u2715"
                    font.pixelSize: 12
                    color: cross.containsMouse ? Colors.accent : Colors.muted

                    MouseArea {
                        id: cross
                        anchors.fill: parent
                        anchors.margins: -6
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.edited(root.items.filter((_, i) => i !== tag.index))
                    }
                }
            }
        }
    }

    ConfigSuggest {
        width: parent.width
        source: root.source
        placeholder: root.placeholder
        adding: true
        onPicked: text => {
            const entry = text.trim()
            if (entry.length > 0 && !root.items.includes(entry))
                root.edited(root.items.concat([entry]))
        }
    }
}
