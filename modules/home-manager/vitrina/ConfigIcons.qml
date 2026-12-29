import QtQuick
import "."

/* The workspace icons: for each, the apps that get it, typed or chosen from the
   ones that are open. The higher of two that both apply wins. */
Column {
    id: root

    property var entries: []
    signal edited(var entries)

    // the usual ones, so that most need no pasting
    readonly property var glyphs: ["\uf11b", "\uf121", "\uf086", "\uf1ff", "\uf04b", "\uf001", "\uf0e0", "\uf15c",
        "\uf03e", "\udb81\udd9f", "\uf120", "\uf07b", "\uf02d", "\uf0ad", "\uf013", "\uf1fc", "\uf130", "\uf03d",
        "\uf0c3", "\uf004", "\uf005", "\uf2d0"]

    spacing: 8

    function copy() {
        return entries.map(e => ({ icon: e.icon, apps: e.apps.slice() }))
    }

    function put(at, key, value) {
        const now = copy()
        now[at][key] = value
        edited(now)
    }

    function raise(at) {
        const now = copy()
        now.splice(at - 1, 0, now.splice(at, 1)[0])
        edited(now)
    }

    Repeater {
        // by count, so that what is open stays open through a change
        model: root.entries.length

        Rectangle {
            id: card
            required property int index
            readonly property var entry: root.entries[index] ?? ({ icon: "", apps: [] })
            property bool picking: false
            property bool choosing: false

            width: root.width
            height: inner.height + 16
            radius: Colors.controlRadius
            color: Colors.cardHover

            Column {
                id: inner
                x: 8
                y: 8
                width: parent.width - 16
                spacing: 8

                Row {
                    width: parent.width
                    spacing: 8

                    PushButton {
                        width: 40
                        anchors.verticalCenter: undefined
                        primary: card.picking
                        onClicked: card.picking = !card.picking

                        Text {
                            anchors.centerIn: parent
                            text: card.entry.icon
                            font.family: "Maple Mono NF"
                            font.pixelSize: 16
                            color: card.picking ? Colors.accentText : Colors.fg
                        }
                    }

                    PushButton {
                        anchors.verticalCenter: undefined
                        primary: card.choosing
                        text: "Choose an open app"
                        onClicked: card.choosing = !card.choosing
                    }

                    PushButton {
                        anchors.verticalCenter: undefined
                        width: 30
                        visible: card.index > 0
                        text: "\u2191"
                        onClicked: root.raise(card.index)
                    }

                    PushButton {
                        anchors.verticalCenter: undefined
                        width: 30
                        text: "\u2715"
                        onClicked: root.edited(root.entries.filter((_, i) => i !== card.index))
                    }
                }

                Flow {
                    width: parent.width
                    spacing: 4
                    visible: card.picking

                    Repeater {
                        model: card.picking ? root.glyphs : []

                        Rectangle {
                            id: swatch
                            required property string modelData
                            width: 32
                            height: 30
                            radius: 8
                            color: modelData === card.entry.icon ? Colors.accent : (hover.containsMouse ? Colors.border : Colors.bg)

                            Text {
                                anchors.centerIn: parent
                                text: swatch.modelData
                                font.family: "Maple Mono NF"
                                font.pixelSize: 15
                                color: swatch.modelData === card.entry.icon ? Colors.accentText : Colors.fg
                            }

                            MouseArea {
                                id: hover
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    card.picking = false
                                    root.put(card.index, "icon", swatch.modelData)
                                }
                            }
                        }
                    }

                    ConfigField {
                        width: 130
                        placeholder: "Or paste one"
                        onReturnOnly: true
                        onCommitted: text => {
                            card.picking = false
                            root.put(card.index, "icon", text.trim())
                            clear()
                        }
                    }
                }

                ConfigList {
                    width: parent.width
                    items: card.entry.apps
                    source: card.choosing ? "window" : ""
                    placeholder: "App id, or title:text, and press Return"
                    onEdited: apps => root.put(card.index, "apps", apps)
                }
            }
        }
    }

    PushButton {
        anchors.verticalCenter: undefined
        text: "Add an icon"
        onClicked: root.edited(root.copy().concat([{ icon: "\uf2d0", apps: [] }]))
    }
}
