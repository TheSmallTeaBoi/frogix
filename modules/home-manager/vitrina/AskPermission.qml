import QtQuick
import Quickshell
import "."

/* "May this app use the camera?" and the like, for the desktop portal
   (system/vitrina-portal/portal.py). Enter picks the lit button, which starts
   on the refusal: these turn up while you are typing something else. Clicking
   outside does nothing, as the portal may remember a refusal. */
Scope {
    id: root

    required property var screen
    property var queue: []
    readonly property var ask: queue.length > 0 ? queue[0] : null
    readonly property bool asking: ask !== null
    property bool mapped: false
    // what is on the panel, kept while it slides away
    property var view: ({ title: "", subtitle: "", body: "", deny: "", grant: "", choices: [] })
    property var picked: ({})

    function permit(request) {
        queue = queue.concat([JSON.parse(request)])
    }

    function unpermit(handle) {
        queue = queue.filter(q => q.handle !== handle)
    }

    function pick(id, value) {
        picked = Object.assign({}, picked, { [id]: value })
    }

    function answer(granted) {
        if (!ask)
            return
        const chosen = Object.entries(picked)
        Quickshell.execDetached(["busctl", "--user", "call", "org.freedesktop.impl.portal.desktop.vitrina",
            "/org/freedesktop/portal/desktop", "dev.frogix.Portal", "Permit", "sba{ss}", ask.handle,
            granted ? "true" : "false", String(chosen.length)].concat(...chosen))
        unpermit(ask.handle)
    }

    onAskChanged: {
        if (ask) {
            leave.stop()
            if (view.handle !== ask.handle) {
                const start = {}
                for (const c of ask.choices)
                    start[c.id] = c.value
                picked = start
            }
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
            width: parent.width - 20
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            textFormat: Text.PlainText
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
        name: "vitrina-permission"

        Column {
            id: content
            property bool allow: false
            width: parent.width
            spacing: 14
            focus: true
            Component.onCompleted: forceActiveFocus()
            Keys.onEscapePressed: root.answer(false)
            Keys.onReturnPressed: root.answer(allow)
            Keys.onEnterPressed: root.answer(allow)
            Keys.onTabPressed: allow = !allow
            Keys.onLeftPressed: allow = false
            Keys.onRightPressed: allow = true

            // the next question starts on the refusal too
            Connections {
                target: root
                function onViewChanged() {
                    content.allow = false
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
                        text: "\uf132"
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
                        text: root.view.subtitle
                        visible: text.length > 0
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        font.pixelSize: 13
                        color: Colors.muted
                    }
                }
            }

            Text {
                width: parent.width
                text: root.view.body
                visible: text.length > 0
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                maximumLineCount: 8
                elide: Text.ElideRight
                font.pixelSize: 13
                color: Colors.muted
            }

            Repeater {
                model: root.view.choices

                Column {
                    id: choice
                    required property var modelData
                    readonly property bool yesNo: modelData.values.length === 0
                    width: content.width
                    spacing: 6

                    Text {
                        visible: !choice.yesNo
                        text: choice.modelData.label
                        textFormat: Text.PlainText
                        font.pixelSize: 13
                        color: Colors.fg
                    }

                    Pill {
                        visible: choice.yesNo
                        width: parent.width
                        text: (lit ? "\u2713  " : "") + choice.modelData.label
                        lit: root.picked[choice.modelData.id] === "true"
                        onClicked: root.pick(choice.modelData.id, lit ? "false" : "true")
                    }

                    Repeater {
                        model: choice.modelData.values

                        Pill {
                            required property var modelData
                            width: choice.width
                            text: modelData[1]
                            lit: root.picked[choice.modelData.id] === modelData[0]
                            onClicked: root.pick(choice.modelData.id, modelData[0])
                        }
                    }
                }
            }

            Row {
                spacing: 8

                Pill {
                    width: (content.width - 8) / 2
                    text: root.view.deny.replace("_", "") || "Deny"
                    lit: !content.allow
                    onClicked: root.answer(false)
                }

                Pill {
                    width: (content.width - 8) / 2
                    text: root.view.grant.replace("_", "") || "Allow"
                    lit: content.allow
                    onClicked: root.answer(true)
                }
            }
        }
    }
}
