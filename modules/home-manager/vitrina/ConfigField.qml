import QtQuick
import "."

/* Text going into the configuration file. One line is written on Return or on
   leaving the field, several on Ctrl+Return or with the button beside it. */
Rectangle {
    id: root

    property string value: ""          // what the file has
    property string placeholder: ""
    property bool multiline: false
    property bool onReturnOnly: false  // leaving the field writes nothing
    readonly property alias text: input.text
    readonly property bool edited: input.text !== value
    signal committed(string text)

    function commit() {
        if (edited)
            committed(input.text)
    }

    function fill(text) {
        input.text = text
        input.forceActiveFocus()
        input.cursorPosition = text.length
    }

    function clear() {
        input.text = ""
    }

    onValueChanged: if (!input.activeFocus) input.text = value
    Component.onCompleted: input.text = value

    height: multiline ? Math.max(64, input.contentHeight + 18) : 30
    radius: Math.min(Colors.controlRadius, 12)
    color: Colors.bg
    border.width: input.activeFocus ? 1 : 0
    border.color: Colors.accent
    clip: true

    TextEdit {
        id: input
        x: 10
        y: root.multiline ? 9 : (parent.height - height) / 2
        width: parent.width - 20
        wrapMode: root.multiline ? TextEdit.Wrap : TextEdit.NoWrap
        textFormat: TextEdit.PlainText
        selectByMouse: true
        font.pixelSize: 13
        font.family: root.multiline ? "Maple Mono NF" : Qt.application.font.family
        color: Colors.fg
        selectionColor: Colors.accent
        selectedTextColor: Colors.accentText

        // or the window would switch pages
        Keys.onUpPressed: event => event.accepted = true
        Keys.onDownPressed: event => event.accepted = true
        Keys.onEscapePressed: {
            text = root.value
            focus = false
        }
        Keys.onPressed: event => {
            if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && (!root.multiline || (event.modifiers & Qt.ControlModifier))) {
                event.accepted = true
                root.commit()
            }
        }
        onActiveFocusChanged: if (!activeFocus && !root.multiline && !root.onReturnOnly) root.commit()
    }

    Text {
        x: 10
        y: input.y
        width: parent.width - 20
        visible: input.text.length === 0
        text: root.placeholder
        elide: Text.ElideRight
        maximumLineCount: 1
        font: input.font
        color: Colors.muted
    }
}
