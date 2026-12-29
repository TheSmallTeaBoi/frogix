import QtQuick
import Quickshell
import Quickshell.Widgets
import "."

/* "Open with", for whatever apps ask the desktop portal
   (system/appchooser/portal.py). Comes out of the bar like the password prompt.
   Click or Enter opens, typing searches every app, Escape or a click outside
   gives up. */
Scope {
    id: root

    required property var screen
    property var queue: []
    readonly property var ask: queue.length > 0 ? queue[0] : null
    readonly property bool asking: ask !== null
    property bool mapped: false
    // what is on the panel, kept while it slides away
    property var view: ({ choices: [], last: "", name: "", uri: "", type: "" })
    property bool everything: false
    property string query: ""

    function choose(request) {
        const next = JSON.parse(request)
        const at = queue.findIndex(q => q.handle === next.handle)
        queue = at < 0 ? queue.concat([next]) : queue.map((q, i) => i === at ? next : q)
    }

    function unchoose(handle) {
        queue = queue.filter(q => q.handle !== handle)
    }

    function answer(id) {
        if (!ask)
            return
        Quickshell.execDetached(["busctl", "--user", "call", "org.freedesktop.impl.portal.desktop.vitrina",
            "/org/freedesktop/portal/desktop", "dev.frogix.Portal", "Answer", "ss", ask.handle, id])
        unchoose(ask.handle)
    }

    onAskChanged: {
        if (ask) {
            leave.stop()
            if (view.handle !== ask.handle) {
                query = ""
                // nothing is known to open this: offer it all
                everything = ask.choices.length === 0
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
        onTriggered: {
            root.mapped = false
            root.view = { choices: [], last: "", name: "", uri: "", type: "" }
        }
    }

    function row(id) {
        const entry = DesktopEntries.byId(id)
        return { id: id, name: entry ? entry.name : id, icon: entry ? entry.icon : "" }
    }

    readonly property var catalog: DesktopEntries.applications.values
        .filter(e => !e.noDisplay)
        .map(e => ({ id: e.id, name: e.name, icon: e.icon, search: e.name.toLowerCase() }))
        .sort((a, b) => a.name.localeCompare(b.name))

    // the apps that say they can, the last used one first; or every app
    readonly property var rows: {
        const q = query.toLowerCase()
        let list
        if (everything || q.length > 0) {
            list = catalog.filter(e => e.search.includes(q))
        } else {
            list = view.choices.map(row)
        }
        const last = list.findIndex(r => r.id === view.last)
        if (last > 0)
            list.unshift(list.splice(last, 1)[0])
        return list
    }

    BarPanel {
        screen: root.screen
        mapped: root.mapped
        asking: root.asking
        name: "vitrina-openwith"
        onOutside: root.answer("")

        Column {
            id: content
            width: parent.width
            spacing: 14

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
                    text: "\uf08e"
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
                    text: "Open with"
                    font.pixelSize: 18
                    font.family: Look.boldFont
                    font.weight: Font.Bold
                    color: Colors.fg
                }

                Text {
                    width: parent.width
                    text: root.view.name || root.view.uri || root.view.type
                    visible: text.length > 0
                    elide: Text.ElideMiddle
                    textFormat: Text.PlainText
                    font.pixelSize: 13
                    color: Colors.muted
                }
            }
        }

        Rectangle {
            width: parent.width
            height: 40
            radius: Colors.controlRadius
            color: Colors.card

            TextInput {
                id: search
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                verticalAlignment: TextInput.AlignVCenter
                clip: true
                focus: true
                font.pixelSize: 14
                color: Colors.fg
                selectionColor: Colors.accent
                selectedTextColor: Colors.accentText
                Component.onCompleted: forceActiveFocus()
                onTextChanged: {
                    root.query = text
                    apps.currentIndex = 0
                }
                onAccepted: if (apps.currentIndex >= 0 && apps.currentIndex < root.rows.length) root.answer(root.rows[apps.currentIndex].id)
                Keys.onEscapePressed: root.answer("")
                Keys.onDownPressed: apps.incrementCurrentIndex()
                Keys.onUpPressed: apps.decrementCurrentIndex()
                Keys.onTabPressed: apps.currentIndex = (apps.currentIndex + 1) % Math.max(1, apps.count)

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: search.text.length === 0
                    text: "Search apps"
                    font.pixelSize: 14
                    color: Colors.muted
                }
            }
        }

        ListView {
            id: apps
            width: parent.width
            height: Math.min(count, 6) * 50
            visible: count > 0
            clip: true
            model: root.rows
            boundsBehavior: Flickable.StopAtBounds
            highlightMoveDuration: Motion.move
            highlightMoveVelocity: -1

            highlight: Rectangle {
                radius: Colors.controlRadius
                color: Colors.accent
            }

            delegate: Item {
                id: entry
                required property var modelData
                required property int index
                readonly property bool current: ListView.isCurrentItem
                width: apps.width
                height: 50

                Row {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    spacing: 12
                    scale: press.pressed ? 0.95 : 1
                    Behavior on scale { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop } }

                    Item {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 32
                        height: 32
                        // empty when the icon theme has nothing by that name
                        readonly property string path: entry.modelData.icon ? Quickshell.iconPath(entry.modelData.icon, true) : ""

                        IconImage {
                            anchors.fill: parent
                            visible: parent.path.length > 0
                            source: parent.path
                        }

                        Rectangle {
                            anchors.fill: parent
                            visible: parent.path.length === 0
                            radius: 16
                            color: entry.current ? Colors.accentText : Colors.card

                            Text {
                                anchors.centerIn: parent
                                text: entry.modelData.name.charAt(0).toUpperCase()
                                textFormat: Text.PlainText
                                font.pixelSize: 15
                                font.family: Look.boldFont
                                font.weight: Font.Bold
                                color: entry.current ? Colors.accent : Colors.fg
                            }
                        }
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: entry.width - 70
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: entry.modelData.name
                        font.pixelSize: 14
                        font.family: Look.boldFont
                        font.weight: Font.Bold
                        color: entry.current ? Colors.accentText : Colors.fg
                    }
                }

                MouseArea {
                    id: press
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onPositionChanged: apps.currentIndex = entry.index
                    onClicked: root.answer(entry.modelData.id)
                }
            }
        }

        Text {
            visible: apps.count === 0
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: "No app by that name"
            font.pixelSize: 13
            color: Colors.muted
        }

        Row {
            spacing: 8

            Repeater {
                model: root.view.choices.length > 0 ? ["all", "cancel"] : ["cancel"]

                Rectangle {
                    id: button
                    required property string modelData
                    width: root.view.choices.length > 0 ? (content.width - 8) / 2 : content.width
                    height: 40
                    radius: Colors.controlRadius
                    color: over.containsMouse ? Colors.cardHover : Colors.card
                    scale: over.pressed ? 0.95 : 1
                    Behavior on color { ColorAnimation { duration: Motion.quick } }
                    Behavior on scale { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop } }

                    Text {
                        anchors.centerIn: parent
                        text: button.modelData === "cancel" ? "Cancel" : (root.everything ? "Suggested" : "All apps")
                        font.pixelSize: 14
                        font.family: Look.boldFont
                        font.weight: Font.Bold
                        color: Colors.fg
                    }

                    MouseArea {
                        id: over
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (button.modelData === "cancel") {
                                root.answer("")
                            } else {
                                root.everything = !root.everything
                                search.forceActiveFocus()
                            }
                        }
                    }
                }
            }
        }
        }
    }
}
