import QtQuick
import Quickshell
import Quickshell.Io
import "."

/* A text field with what could go in it listed underneath: monitors, fonts,
   time zones, apps, or the contents of a folder. Anything can still be typed. */
Column {
    id: root

    property string source: ""         // monitor, font, timezone, app, window, file, dir
    property string value: ""
    property string placeholder: ""
    property bool adding: false        // empties itself once something is picked
    signal picked(string text)

    readonly property bool paths: source === "file" || source === "dir"
    // what is typed, while it differs from what is there
    readonly property string typed: field.text === value ? "" : field.text
    // the folder being listed
    readonly property string folder: {
        const at = field.text.lastIndexOf("/")
        return at < 0 ? Quickshell.env("HOME") + "/" : field.text.slice(0, at + 1)
    }
    property var entries: []
    property var zones: []
    property var windows: []           // open ones, one of each app

    readonly property var found: {
        if (source === "")
            return []
        if (paths) {
            // untouched, the whole folder is shown, to pick a neighbour from
            const start = typed.slice(typed.lastIndexOf("/") + 1).toLowerCase()
            return entries.filter(e => (source === "file" || e.endsWith("/"))
                    && (start.startsWith(".") || !e.startsWith("."))
                    && e.toLowerCase().startsWith(start))
                .map(e => ({ key: folder + e, label: e }))
        }
        let all = []
        if (source === "monitor")
            all = Quickshell.screens.map(s => ({ key: s.name, label: s.name + "  " + s.width + " \u00d7 " + s.height }))
        else if (source === "font")
            all = Qt.fontFamilies().map(f => ({ key: f, label: f }))
        else if (source === "timezone")
            all = zones.map(z => ({ key: z, label: z }))
        else if (source === "window")
            all = windows.map(w => ({ key: w.app_id, label: w.app_id + "  \u2014  " + w.title }))
        else if (source === "app")
            all = DesktopEntries.applications.values.map(a => ({ key: a.id + ".desktop", label: a.name }))
                .sort((a, b) => a.label.localeCompare(b.label))
        const q = typed.toLowerCase()
        return all.filter(o => (o.key + " " + o.label).toLowerCase().includes(q))
    }

    function pick(text) {
        picked(text)
        if (adding)
            field.clear()
    }

    function choose(entry) {
        // a folder opens; Return or the button takes it
        if (paths && entry.key.endsWith("/"))
            field.fill(entry.key)
        else
            pick(entry.key)
    }

    function list() {
        if (paths && !ls.running) {
            ls.asked = folder
            ls.command = ["ls", "-1ApL", "--", folder]
            ls.running = true
        }
    }

    spacing: 6
    onFolderChanged: list()
    onSourceChanged: load()
    Component.onCompleted: load()

    function load() {
        list()
        if (source === "timezone")
            timedatectl.running = true
        if (source === "window")
            niri.running = true
    }

    Process {
        id: niri
        command: ["sh", "-c", "NIRI_SOCKET=${NIRI_SOCKET:-$(ls \"$XDG_RUNTIME_DIR\"/niri*.sock | head -1)} exec niri msg --json windows"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const seen = new Map(JSON.parse(text).filter(w => w.app_id).map(w => [w.app_id, w]))
                    root.windows = Array.from(seen.values()).sort((a, b) => a.app_id.localeCompare(b.app_id))
                } catch (e) {
                    root.windows = []
                }
            }
        }
    }

    Process {
        id: ls
        property string asked: ""
        stdout: StdioCollector { id: names }
        onExited: code => {
            root.entries = names.text.split("\n").filter(n => n.length > 0)
            if (asked !== root.folder)
                Qt.callLater(root.list)
        }
    }

    Process {
        id: timedatectl
        command: ["timedatectl", "list-timezones"]
        stdout: StdioCollector {
            onStreamFinished: root.zones = text.split("\n").filter(z => z.length > 0)
        }
    }

    Row {
        width: parent.width
        spacing: 8

        ConfigField {
            id: field
            width: parent.width - (use.visible ? use.width + 8 : 0)
            value: root.value
            placeholder: root.placeholder
            // leaving the field must not take a half typed path or search
            onReturnOnly: true
            onCommitted: text => root.pick(text)
        }

        PushButton {
            id: use
            visible: root.source === "dir" && field.text.length > 1 && field.text !== root.value
            text: "Use this folder"
            onClicked: root.pick(field.text.replace(/(.)\/$/, "$1"))
        }
    }

    Rectangle {
        visible: root.source !== "" && root.found.length > 0
        width: parent.width
        height: matches.height + 8
        radius: Colors.controlRadius
        color: Colors.bg

        ListView {
            id: matches
            WheelScroll { view: matches }
            x: 4
            y: 4
            width: parent.width - 8
            height: Math.min(6, count) * 30
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: root.found

            // opens where the current one is
            function show() {
                const at = root.found.findIndex(o => o.key === root.value)
                if (at >= 0)
                    positionViewAtIndex(at, ListView.Center)
            }
            onCountChanged: Qt.callLater(show)

            delegate: Rectangle {
                id: entry
                required property var modelData
                readonly property bool on: modelData.key === root.value
                width: matches.width
                height: 30
                radius: Math.max(0, Colors.controlRadius - 4)
                color: on ? Colors.selected : (hover.containsMouse ? Colors.card : "transparent")

                Text {
                    x: 10
                    width: parent.width - 20
                    anchors.verticalCenter: parent.verticalCenter
                    text: entry.modelData.label
                    elide: Text.ElideRight
                    font.pixelSize: 13
                    color: entry.on ? Colors.selectedText : Colors.fg
                }

                MouseArea {
                    id: hover
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.choose(entry.modelData)
                }
            }
        }
    }
}
