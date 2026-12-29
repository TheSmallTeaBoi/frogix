import QtQuick
import "."

/* Names and their values, as a small table. */
Column {
    id: root

    property var values: ({})
    signal edited(var values)

    spacing: 6

    function put(name, value) {
        const now = Object.assign({}, values)
        if (value === null)
            delete now[name]
        else
            now[name] = value
        edited(now)
    }

    function add() {
        const n = name.text.trim()
        if (n.length === 0)
            return
        put(n, other.text)
        name.clear()
        other.clear()
    }

    Repeater {
        model: Object.keys(root.values)

        Row {
            id: pair
            required property string modelData
            width: root.width
            spacing: 8

            Text {
                width: parent.width * 0.35
                anchors.verticalCenter: parent.verticalCenter
                text: pair.modelData
                elide: Text.ElideMiddle
                font.pixelSize: 13
                color: Colors.fg
            }

            ConfigField {
                width: parent.width * 0.65 - 46
                value: String(root.values[pair.modelData] ?? "")
                onCommitted: text => root.put(pair.modelData, text)
            }

            PushButton {
                width: 30
                text: "\u2715"
                onClicked: root.put(pair.modelData, null)
            }
        }
    }

    Row {
        width: parent.width
        spacing: 8

        ConfigField {
            id: name
            width: parent.width * 0.35
            placeholder: "Name"
            onReturnOnly: true
            onCommitted: root.add()
        }

        ConfigField {
            id: other
            width: parent.width * 0.65 - 76
            placeholder: "Value"
            onReturnOnly: true
            onCommitted: root.add()
        }

        PushButton {
            width: 60
            enabled: name.text.trim().length > 0
            text: "Add"
            onClicked: root.add()
        }
    }
}
