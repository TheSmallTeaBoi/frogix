import QtQuick
import "."

/* A number, or an HH:MM time of day. A slider where both ends are known and
   near enough to drag between, else a step down and a step up. Writes once the
   clicking or dragging stops. */
Row {
    id: root

    property var value                 // number, "HH:MM", or null
    property var min
    property var max
    property bool whole: true
    property bool time: false
    property string unit: ""
    property bool optional: false      // can be unset, so a place is typed
    signal picked(var value)
    signal refused()

    readonly property bool slides: !time && !optional && min !== undefined && max !== undefined && max - min <= 5000
    readonly property real step: time ? 15 : !whole ? (max !== undefined && max - min <= 4 ? 0.05 : 1) : (max - min > 1000 ? 100 : 1)
    property var draft: value

    spacing: 6
    onValueChanged: draft = value

    function shown(v) {
        return v === null || v === undefined ? "" : String(v)
    }

    function hold(v) {
        draft = v
        settle.restart()
    }

    function clamp(n) {
        n = Math.max(min ?? -Infinity, Math.min(max ?? Infinity, n))
        return whole ? Math.round(n) : Math.round(n * 100) / 100
    }

    function move(by) {
        if (time) {
            const parts = String(draft ?? "00:00").split(":")
            const at = (Number(parts[0]) * 60 + Number(parts[1]) + by * step + 1440) % 1440
            hold(String(Math.floor(at / 60)).padStart(2, "0") + ":" + String(at % 60).padStart(2, "0"))
        } else {
            hold(clamp(Number(draft ?? 0) + by * step))
        }
    }

    function typed(text) {
        if (text.trim().length === 0)
            return picked(null)
        if (time)
            return /^([01][0-9]|2[0-3]):[0-5][0-9]$/.test(text) ? picked(text) : refused()
        const n = Number(text)
        if (isFinite(n))
            picked(clamp(n))
        else
            refused()
    }

    Timer {
        id: settle
        interval: 500
        onTriggered: if (root.draft !== root.value) root.picked(root.draft)
    }

    Slider {
        anchors.verticalCenter: parent.verticalCenter
        visible: root.slides
        width: 130
        wheel: false
        value: root.slides ? (Number(root.draft ?? root.min) - root.min) / (root.max - root.min) : 0
        onMoved: at => root.hold(root.clamp(Math.round((root.min + at * (root.max - root.min)) / root.step) * root.step))
    }

    PushButton {
        visible: !root.slides
        width: 30
        text: "\u2212"
        onClicked: root.move(-1)
    }

    ConfigField {
        anchors.verticalCenter: parent.verticalCenter
        width: 70
        value: root.shown(root.draft)
        placeholder: "Not set"
        onCommitted: text => root.typed(text)
    }

    PushButton {
        visible: !root.slides
        width: 30
        text: "+"
        onClicked: root.move(1)
    }

    Text {
        anchors.verticalCenter: parent.verticalCenter
        visible: root.unit.length > 0
        text: root.unit
        font.pixelSize: 12
        color: Colors.muted
    }
}
