import QtQuick
import Quickshell.Io
import "."

/* Every frogix option, as a form over the host's configuration file, and the
   button that puts the file in use. The options come from the modules
   themselves, through frogix-config. */
Column {
    id: root
    required property var host

    readonly property var job: host.updateJob
    readonly property bool busy: job.running === true

    property string file: ""
    property bool pending: false
    property var byId: ({})
    property var areas: []             // [{ name, category, first, ids }] on screen
    property var unfolded: ({})
    property string search: ""
    property string only: "all"
    property string problem: ""
    property var queue: []

    spacing: 20
    Component.onCompleted: {
        host.refreshUpdates(false)
        run(["list"])
    }
    onBusyChanged: if (!busy) run(["list"])
    onSearchChanged: sift()
    onOnlyChanged: sift()

    function idOf(option) {
        return option.scope + ":" + option.path.join(".")
    }

    function write(ident, how, what) {
        run(["set", ident, how, what])
    }

    function reset(ident) {
        run(["unset", ident])
    }

    function complain(text) {
        problem = text
    }

    /* one at a time: each rewrites the file the next one reads */
    function run(args) {
        queue = queue.concat([args])
        next()
    }

    function next() {
        if (config.running || queue.length === 0)
            return
        config.command = ["frogix-config"].concat(queue[0])
        queue = queue.slice(1)
        config.running = true
    }

    function take(listing) {
        const found = {}
        for (const option of listing.options)
            found[idOf(option)] = option
        file = listing.file
        pending = listing.pending
        byId = found
        sift()
    }

    /* the rows are only rebuilt when which ones are shown changes, so that
       what is open stays open after a change */
    function sift() {
        const words = search.toLowerCase().split(/\s+/).filter(w => w.length > 0)
        const groups = {}
        for (const ident in byId) {
            const option = byId[ident]
            if (only === "mine" && option.set === null)
                continue
            const about = [option.category, option.area, option.name, option.summary, option.path.join("."), option.description].join(" ").toLowerCase()
            if (!words.every(w => about.includes(w)))
                continue
            const key = option.category + "/" + option.area
            groups[key] = groups[key] ?? { name: option.area, category: option.category, ids: [] }
            groups[key].ids.push(ident)
        }
        // each feature stays together, its switch first
        const rank = id => byId[id].path[0] + (byId[id].path.length === 2 && byId[id].path[1] === "enable" ? " 0 " : " 1 ") + byId[id].path.join(".")
        const now = Object.keys(groups).sort().map(key => groups[key])
        now.forEach((group, i) => {
            group.first = i === 0 || now[i - 1].category !== group.category
            group.ids.sort((a, b) => rank(a).localeCompare(rank(b)))
        })
        if (JSON.stringify(now) !== JSON.stringify(areas))
            areas = now
    }

    Process {
        id: config
        stdout: StdioCollector { id: out }
        stderr: StdioCollector { id: err }
        onExited: code => {
            if (code === 0) {
                try {
                    root.take(JSON.parse(out.text))
                    if (config.command[1] !== "list")
                        root.problem = ""
                } catch (e) {
                    root.problem = "Could not read the configuration."
                }
            } else {
                root.problem = err.text.trim() || "Could not read the configuration."
            }
            Qt.callLater(root.next)
        }
    }

    Rectangle {
        width: parent.width
        height: card.height + 36
        radius: Colors.cardRadius
        color: Colors.card

        Column {
            id: card
            x: 18
            y: 18
            width: parent.width - 36
            spacing: 14

            Item {
                width: parent.width
                height: Math.max(words.height, 32)

                Column {
                    id: words
                    width: parent.width - (apply.visible ? apply.width + 16 : 0)
                    spacing: 3

                    Text {
                        width: parent.width
                        wrapMode: Text.Wrap
                        font.pixelSize: 17
                        font.family: Look.boldFont
                        font.weight: Font.Black
                        color: Colors.fg
                        text: {
                            if (root.busy)
                                return root.job.step
                            if (root.host.updateAsked && root.job.message)
                                return root.job.good ? root.job.message : "That did not work"
                            return root.pending ? "Changes are waiting to be applied" : "Your configuration"
                        }
                    }

                    Text {
                        width: parent.width
                        wrapMode: Text.Wrap
                        font.pixelSize: 12
                        color: Colors.muted
                        text: {
                            if (root.busy)
                                return root.job.total ? root.job.done + " of " + root.job.total + " parts. You can close this window." : "You can close this window."
                            if (root.host.updateAsked && root.job.message && !root.job.good)
                                return root.job.message
                            return root.host.hasUpdates ? root.file : root.file + "\nRebuild with nixos-rebuild to use your changes."
                        }
                    }
                }

                PushButton {
                    id: apply
                    anchors.right: parent.right
                    visible: root.host.hasUpdates && !root.busy
                    primary: root.pending
                    text: "Apply"
                    onClicked: root.host.startUpdate(["rebuild"])
                }
            }

            UpdateProgress { job: root.job }
        }
    }

    Text {
        width: parent.width
        visible: root.problem.length > 0
        text: root.problem
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        font.pixelSize: 13
        font.family: Look.boldFont
        font.weight: Font.Bold
        color: Colors.fg
    }

    Item {
        width: parent.width
        height: 32

        ConfigField {
            id: find
            width: parent.width - which.width - 10
            height: 32
            placeholder: "Search"
            onTextChanged: root.search = text
        }

        Choice {
            id: which
            anchors.right: parent.right
            options: [{ key: "all", label: "All" }, { key: "mine", label: "In your file" }]
            cell: 96
            value: root.only
            onChosen: key => root.only = key
        }
    }

    Repeater {
        model: root.areas

        Column {
            id: group
            required property var modelData
            width: root.width
            spacing: 10

            Text {
                x: 4
                visible: group.modelData.first
                topPadding: 6
                text: group.modelData.category
                font.pixelSize: 18
                font.family: Look.boldFont
                font.weight: Font.Black
                color: Colors.fg
            }

        Rectangle {
            id: area
            readonly property var modelData: group.modelData
            readonly property bool open: root.search.length > 0 || root.only === "mine" || root.unfolded[modelData.name] === true
            width: group.width
            height: inner.height + 12
            radius: Colors.cardRadius
            color: Colors.card

            Column {
                id: inner
                x: 6
                y: 6
                width: parent.width - 12

                Item {
                    width: parent.width
                    height: 34

                    Text {
                        x: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: area.modelData.name
                        font.pixelSize: 14
                        font.family: Look.boldFont
                        font.weight: Font.Bold
                        color: Colors.fg
                    }

                    Text {
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: area.modelData.ids.length + "  " + (area.open ? "\uf077" : "\uf078")
                        font.family: "Maple Mono NF"
                        font.pixelSize: 11
                        color: Colors.muted
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            const now = Object.assign({}, root.unfolded)
                            now[area.modelData.name] = !area.open
                            root.unfolded = now
                        }
                    }
                }

                Repeater {
                    model: area.open ? area.modelData.ids : []

                    ConfigRow {
                        required property string modelData
                        ident: modelData
                        option: root.byId[modelData]
                        page: root
                    }
                }
            }
        }
        }
    }
}
