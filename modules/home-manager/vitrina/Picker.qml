import QtQuick
import "."

/* Pick one of many. The list opens below the row, so nothing covers anything. */
Column {
    id: root

    property alias host: row.host
    property alias pref: row.pref
    property alias icon: row.icon
    property alias title: row.title
    property alias note: row.note
    property alias locked: row.locked
    property alias lockName: row.lockName
    property var options: []            // [{ key, label }]
    property var value: pref.length > 0 && host ? host.pref(pref) : undefined
    property string empty: "Choose"     // on the button while nothing is chosen
    property bool open: false
    readonly property bool searchable: options.length > 9
    readonly property var found: {
        const q = search.text.trim().toLowerCase()
        return q.length === 0 ? options : options.filter(o => o.label.toLowerCase().includes(q))
    }

    signal chosen(var key)

    function choose(key) {
        open = false
        if (pref.length > 0)
            host.setPref(pref, key)
        chosen(key)
    }

    width: parent ? parent.width : 0

    SetRow {
        id: row
        clickable: true
        onClicked: root.open = !root.open

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: {
                const o = root.options.find(o => o.key === root.value)
                return o ? o.label : root.empty
            }
            font.pixelSize: 13
            font.family: Look.boldFont
            font.weight: Font.Bold
            color: Colors.fg
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: !root.locked
            text: "\uf078"
            font.family: "Maple Mono NF"
            font.pixelSize: 10
            color: Colors.muted
            rotation: root.open ? 180 : 0
            Behavior on rotation { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.swell } }
        }
    }

    Item {
        width: parent.width
        height: root.open ? inner.height + 8 : 0
        visible: height > 0.5
        clip: true
        Behavior on height { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.glide } }

        Rectangle {
            id: inner
            x: 6
            width: parent.width - 12
            height: (root.searchable ? 40 : 0) + list.height + 8
            radius: Colors.controlRadius
            color: Colors.bg

            TextInput {
                id: search
                visible: root.searchable
                x: 14
                width: parent.width - 28
                height: 40
                verticalAlignment: TextInput.AlignVCenter
                font.pixelSize: 13
                color: Colors.fg
                selectionColor: Colors.accent
                selectedTextColor: Colors.accentText
                focus: root.open
                Keys.onEscapePressed: root.open = false
                onAccepted: if (root.found.length > 0) root.choose(root.found[0].key)

                Connections {
                    target: root
                    function onOpenChanged() {
                        search.text = ""
                        if (root.open && root.searchable)
                            search.forceActiveFocus()
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: search.text.length === 0
                    text: "Search"
                    font.pixelSize: 13
                    color: Colors.muted
                }
            }

            ListView {
                id: list
                WheelScroll { view: list }
                x: 4
                y: root.searchable ? 40 : 4
                width: parent.width - 8
                height: Math.min(7, Math.max(1, root.found.length)) * 34
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: root.found

                Text {
                    anchors.centerIn: parent
                    visible: list.count === 0
                    text: "Nothing found"
                    font.pixelSize: 13
                    color: Colors.muted
                }

                delegate: Rectangle {
                    id: option
                    required property var modelData
                    readonly property bool on: modelData.key === root.value
                    width: list.width
                    height: 34
                    radius: Math.max(0, Colors.controlRadius - 4)
                    color: on ? Colors.selected : (hover.containsMouse ? Colors.card : "transparent")
                    Behavior on color { ColorAnimation { duration: Motion.quick } }

                    Text {
                        x: 10
                        width: parent.width - 20
                        anchors.verticalCenter: parent.verticalCenter
                        text: option.modelData.label
                        elide: Text.ElideRight
                        font.pixelSize: 13
                        font.family: option.on ? Look.boldFont : Qt.application.font.family
                        font.weight: option.on ? Font.Bold : Font.Normal
                        color: option.on ? Colors.selectedText : Colors.fg
                    }

                    MouseArea {
                        id: hover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.choose(option.modelData.key)
                    }
                }
            }
        }
    }
}
