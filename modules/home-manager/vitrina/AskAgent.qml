import QtQuick
import Quickshell
import Quickshell.Io
import "."

/* Bluetooth pairing questions and network passwords
   (system/vitrina-agent/agent.py). `kind` is "confirm" (yes or no, Enter
   starting on no), "input" (fields to type) or "show" (a code to read off).
   Escape refuses. Answers go back on a socket, not a command line. */
Scope {
    id: root

    required property var screen
    property var queue: []
    readonly property var ask: queue.length > 0 ? queue[0] : null
    readonly property bool asking: ask !== null
    property bool mapped: false
    // what is on the panel, kept while it slides away
    property var view: ({ kind: "", icon: "", title: "", text: "", code: "", fields: [], yes: "", no: "" })
    property var typed: ({})
    property var outbox: []

    function prompt(request) {
        const next = JSON.parse(request)
        const at = queue.findIndex(q => q.id === next.id)
        queue = at < 0 ? queue.concat([next]) : queue.map((q, i) => i === at ? next : q)
    }

    function unprompt(id) {
        queue = queue.filter(q => q.id !== id)
    }

    function answer(ok) {
        if (!ask)
            return
        const fields = ask.fields || []
        if (ok && fields.some(f => !typed[f.key]))
            return
        outbox = outbox.concat([JSON.stringify({ id: ask.id, ok: ok, values: ok ? typed : {} }) + "\n"])
        typed = ({})
        socket.connected = true
        send()
        unprompt(ask.id)
    }

    function send() {
        if (!socket.connected || outbox.length === 0)
            return
        socket.write(outbox.join(""))
        socket.flush()
        outbox = []
    }

    Socket {
        id: socket
        path: `${Quickshell.env("XDG_RUNTIME_DIR")}/vitrina-agent.sock`
        onConnectionStateChanged: root.send()
    }

    onAskChanged: {
        if (ask) {
            leave.stop()
            if (view.id !== ask.id)
                typed = ({})
            view = ask
            mapped = true
        } else {
            leave.restart()
        }
    }

    Timer {
        id: leave
        interval: Motion.panel
        onTriggered: root.mapped = false
    }

    component Pill: Rectangle {
        id: pill
        property string text
        property bool lit: false
        signal clicked()

        height: 40
        radius: Colors.controlRadius
        color: lit ? (over.containsMouse ? Qt.lighter(Colors.accent, 1.08) : Colors.accent) : (over.containsMouse ? Colors.cardHover : Colors.card)
        scale: over.pressed ? 0.95 : 1
        Behavior on color { ColorAnimation { duration: Motion.quick } }
        Behavior on scale { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop } }

        Text {
            anchors.centerIn: parent
            text: pill.text
            font.pixelSize: 14
            font.family: Look.boldFont
            font.weight: Font.Bold
            color: pill.lit ? Colors.accentText : Colors.fg
        }

        MouseArea {
            id: over
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: pill.clicked()
        }
    }

    BarPanel {
        screen: root.screen
        mapped: root.mapped
        asking: root.asking
        name: "vitrina-agent"

        Column {
            id: content
            property bool accept: false
            readonly property var fields: root.view.fields || []
            width: parent.width
            spacing: 14
            focus: true
            Component.onCompleted: if (fields.length === 0) forceActiveFocus()
            Keys.onEscapePressed: root.answer(false)
            Keys.onReturnPressed: root.answer(accept && root.view.kind === "confirm")
            Keys.onEnterPressed: root.answer(accept && root.view.kind === "confirm")
            Keys.onTabPressed: accept = !accept
            Keys.onLeftPressed: accept = false
            Keys.onRightPressed: accept = true

            // the next question starts on the refusal too
            Connections {
                target: root
                function onViewChanged() {
                    content.accept = false
                    if (content.fields.length === 0)
                        content.forceActiveFocus()
                }
            }

            Row {
                width: parent.width
                spacing: 14

                Rectangle {
                    id: badge
                    width: 44
                    height: 44
                    radius: 22
                    color: Colors.accent

                    Text {
                        anchors.centerIn: parent
                        text: root.view.icon === "bluetooth" ? "\uf294" : (root.view.icon === "wifi" ? "\uf1eb" : "\uf084")
                        font.family: "Maple Mono NF"
                        font.pixelSize: 19
                        color: Colors.accentText
                    }
                }

                Column {
                    width: parent.width - badge.width - parent.spacing
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 3

                    Text {
                        width: parent.width
                        text: root.view.title
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        font.pixelSize: 18
                        font.family: Look.boldFont
                        font.weight: Font.Bold
                        color: Colors.fg
                    }

                    Text {
                        width: parent.width
                        text: root.view.text
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        font.pixelSize: 13
                        color: Colors.muted
                    }
                }
            }

            Text {
                width: parent.width
                visible: text.length > 0
                text: root.view.code || ""
                textFormat: Text.PlainText
                horizontalAlignment: Text.AlignHCenter
                font.pixelSize: 36
                font.letterSpacing: 6
                font.family: Look.boldFont
                font.weight: Font.Bold
                color: Colors.fg
            }

            Repeater {
                model: content.fields

                Rectangle {
                    id: field
                    required property var modelData
                    required property int index
                    width: content.width
                    height: 42
                    radius: Colors.controlRadius
                    color: Colors.card

                    TextInput {
                        id: input
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 14
                        verticalAlignment: TextInput.AlignVCenter
                        clip: true
                        activeFocusOnTab: true
                        echoMode: field.modelData.secret ? TextInput.Password : TextInput.Normal
                        passwordCharacter: "\u25cf"
                        font.pixelSize: 14
                        color: Colors.fg
                        selectionColor: Colors.accent
                        selectedTextColor: Colors.accentText
                        Component.onCompleted: if (field.index === 0) forceActiveFocus()
                        onTextChanged: root.typed[field.modelData.key] = text
                        onAccepted: root.answer(true)
                        Keys.onEscapePressed: root.answer(false)

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: input.text.length === 0
                            text: field.modelData.label
                            textFormat: Text.PlainText
                            font.pixelSize: 14
                            color: Colors.muted
                        }
                    }
                }
            }

            Row {
                spacing: 8

                Pill {
                    width: root.view.kind === "show" ? content.width : (content.width - 8) / 2
                    text: root.view.no
                    lit: root.view.kind === "confirm" && !content.accept
                    onClicked: root.answer(false)
                }

                Pill {
                    visible: root.view.kind !== "show"
                    width: (content.width - 8) / 2
                    text: root.view.yes || ""
                    lit: root.view.kind === "input" || content.accept
                    onClicked: root.answer(true)
                }
            }
        }
    }
}
