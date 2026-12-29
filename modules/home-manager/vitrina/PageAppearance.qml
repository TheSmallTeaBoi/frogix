import QtQuick
import Quickshell.Widgets
import "."

/* Light or dark, and the wallpaper everything takes its colours from. */
Column {
    id: root
    required property var host
    property real room: 600        // the grid takes what is left of this

    spacing: 20
    Component.onCompleted: host.refreshWallpapers()

    SetGroup {
        id: top

        SetRow {
            host: root.host
            pref: "pywal.mode"
            title: "Mode"
            note: root.host.riceChoice === "auto" ? "Light during the day, dark at night" : ""
            height: 54

            Choice {
                cell: 72
                options: [{ key: "dark", label: "Dark" }, { key: "light", label: "Light" }, { key: "auto", label: "Auto" }]
                value: root.host.riceChoice
                onChosen: (key, item, mouse) => {
                    root.host.waveFromSettings(item, mouse)
                    root.host.setRiceMode(key)
                }
            }
        }

        PrefToggle {
            host: root.host
            pref: "look.floatingBar"
            title: "Floating bar"
            note: "Separate the bar into rounded pills"
        }

        PrefToggle {
            host: root.host
            pref: "look.reduceMotion"
            title: "Less movement"
            note: "Things fade instead of moving"
        }

        PrefToggle {
            host: root.host
            pref: "look.idleMotion"
            title: "Idle animations"
            note: "Workspaces and the lock screen stir now and then"
        }

        SetRow {
            host: root.host
            pref: "pywal.cycleInterval"
            title: "New wallpaper every"

            Choice {
                cell: 62
                options: [{ key: 0, label: "Off" }, { key: 5, label: "5 min" }, { key: 15, label: "15 min" }, { key: 30, label: "30 min" }, { key: 60, label: "1 hour" }, { key: 120, label: "2 hours" }]
                value: root.host.walCycleEnabled ? root.host.walCycleMins : 0
                onChosen: (key) => root.host.setWalCycle(key)
            }
        }

        PrefToggle {
            host: root.host
            pref: "pywal.matchMode"
            title: "Match wallpapers to the mode"
            note: "Dark pictures in dark mode, bright ones in light mode"
        }

        SetRow {
            id: precacheRow
            readonly property var job: root.host.precacheJob
            readonly property var info: root.host.precacheStatus
            readonly property bool busy: job.running === true
            readonly property int cached: info.cached ?? 0
            readonly property int total: info.total ?? 0
            title: busy ? (job.step ?? "Generating colour cache") : "Colour cache"
            note: {
                if (busy)
                    return job.total ? job.done + " of " + job.total + " wallpapers. You can close this window." : "You can close this window."
                if (root.host.precacheAsked && job.message)
                    return job.message
                if (total > 0)
                    return cached >= total ? "All " + total + " wallpapers cached" : cached + " of " + total + " wallpapers cached"
                return "Pre-generate palettes so switching wallpapers is faster"
            }

            PushButton {
                visible: !precacheRow.busy
                text: "Pre-generate"
                enabled: precacheRow.total > 0
                onClicked: root.host.startPrecache()
            }

            PushButton {
                visible: precacheRow.busy
                text: "Stop"
                onClicked: root.host.stopPrecache()
            }
        }

        Item {
            visible: precacheRow.busy
            width: parent.width
            height: 16

            Rectangle {
                id: precacheTrack
                readonly property bool known: (precacheRow.job.part ?? -1) >= 0
                x: 12
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 24
                height: 6
                radius: 3
                color: Colors.bg
                clip: true

                Rectangle {
                    height: parent.height
                    radius: 3
                    color: Colors.accent
                    width: precacheTrack.known ? Math.max(6, precacheTrack.width * precacheRow.job.part) : precacheTrack.width * 0.25
                    x: precacheTrack.known ? 0 : precacheWander.at * (precacheTrack.width - width)
                    Behavior on width { NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.glide } }
                }

                SequentialAnimation {
                    id: precacheWander
                    property real at: 0
                    running: precacheTrack.visible && !precacheTrack.known
                    loops: Animation.Infinite
                    NumberAnimation { target: precacheWander; property: "at"; from: 0; to: 1; duration: 900; easing.type: Easing.InOutSine }
                    NumberAnimation { target: precacheWander; property: "at"; from: 1; to: 0; duration: 900; easing.type: Easing.InOutSine }
                }
            }
        }
    }

    Column {
        width: parent.width
        spacing: 10

        Item {
            id: bar
            width: parent.width
            height: 32

            Text {
                x: 4
                anchors.verticalCenter: parent.verticalCenter
                text: "Wallpaper"
                font.pixelSize: 14
                font.family: Look.boldFont
                font.weight: Font.Bold
                color: Colors.fg
            }

            Row {
                anchors.right: parent.right
                height: parent.height
                spacing: 10

                Choice {
                    cell: 86
                    color: Colors.card
                    options: [{ key: "all", label: "All" }, { key: "favourites", label: "Favourites" }, { key: "hidden", label: "Hidden" }]
                    value: root.host.wallFilter
                    onChosen: (key) => root.host.wallFilter = key
                }

                PushButton {
                    text: "Shuffle"
                    onClicked: (item, mouse) => {
                        root.host.waveFromSettings(item, mouse)
                        root.host.shuffleWallpaper()
                    }
                }
            }
        }

        GridView {
            id: grid
            WheelScroll { view: grid }
            width: parent.width
            height: Math.max(240, root.room - top.height - bar.height - 30)
            cellWidth: width / Math.max(2, Math.floor(width / 150))
            cellHeight: cellWidth * 0.62
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            cacheBuffer: 400
            model: root.host.shownWallpapers

            // open on the one in use
            property bool placed: false
            onCountChanged: {
                if (count > 0 && !placed)
                    Qt.callLater(() => positionViewAtIndex(Math.max(0, root.host.shownWallpapers.indexOf(root.host.currentWallpaper)), GridView.Center))
                placed = count > 0
            }

            function mark(kind, path) {
                const y = contentY
                root.host.markWallpaper(kind, path)
                forceLayout()
                contentY = Math.min(y, Math.max(0, contentHeight - height))
            }

            Text {
                anchors.centerIn: parent
                width: parent.width - 80
                visible: grid.count === 0
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: root.host.wallpapers.length === 0 ? "No wallpapers yet. Put some pictures in " + root.host.wallpapersDir
                    : (root.host.wallFilter === "hidden" ? "Nothing hidden. Shuffle can pick any wallpaper."
                    : "No favourites yet. Point at a wallpaper and press the heart.")
                font.pixelSize: 13
                color: Colors.muted
            }

            delegate: Item {
                id: thumb
                required property string modelData
                readonly property bool pending: root.host.pendingWallpaper === modelData
                readonly property bool current: root.host.pendingWallpaper === "" && root.host.currentWallpaper === modelData
                width: grid.cellWidth
                height: grid.cellHeight

                ClippingRectangle {
                    anchors.fill: parent
                    anchors.margins: 4
                    radius: Colors.controlRadius
                    color: Colors.card
                    scale: hover.pressed ? 0.93 : (hover.containsMouse ? 1.03 : 1)
                    Behavior on scale { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop } }

                    Image {
                        anchors.fill: parent
                        source: "file://" + thumb.modelData.split("/").map(encodeURIComponent).join("/")
                        sourceSize: Qt.size(320, 200)
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        opacity: status === Image.Ready ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: Motion.fade } }
                    }

                    /* a click answers at once, before the wave arrives */
                    Rectangle {
                        anchors.fill: parent
                        color: Colors.alpha(Colors.bg, "99")
                        opacity: thumb.pending ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: Motion.quick } }

                        Row {
                            anchors.centerIn: parent
                            spacing: 5

                            Repeater {
                                model: 3

                                Rectangle {
                                    id: dot
                                    required property int index
                                    width: 8
                                    height: 8
                                    radius: 4
                                    color: Colors.accent

                                    SequentialAnimation on scale {
                                        running: thumb.pending
                                        loops: Animation.Infinite
                                        PauseAnimation { duration: dot.index * 110 }
                                        NumberAnimation { to: 0.4; duration: 220; easing.type: Easing.InOutSine }
                                        NumberAnimation { to: 1; duration: 220; easing.type: Easing.InOutSine }
                                        PauseAnimation { duration: (2 - dot.index) * 110 }
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        x: parent.width - width - 7
                        y: 7
                        width: 24
                        height: 24
                        radius: 12
                        color: Colors.accent
                        scale: thumb.current ? 1 : 0
                        visible: scale > 0.01
                        Behavior on scale { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop } }

                        Text {
                            anchors.centerIn: parent
                            text: "\uf00c"
                            font.family: "Maple Mono NF"
                            font.pixelSize: 12
                            color: Colors.accentText
                        }
                    }

                    MouseArea {
                        id: hover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: (mouse) => {
                            root.host.waveFromSettings(hover, mouse)
                            root.host.applyWallpaper(thumb.modelData)
                        }
                    }

                    Row {
                        x: 7
                        y: parent.height - height - 7
                        spacing: 5

                        Repeater {
                            model: ["favourite", "hide"]

                            Rectangle {
                                id: button
                                required property string modelData
                                readonly property bool heart: modelData === "favourite"
                                readonly property bool on: (heart ? root.host.favouriteWalls : root.host.hiddenWalls).includes(thumb.modelData)
                                // a favourite keeps its heart, the rest shows on hover
                                readonly property bool wanted: hover.containsMouse || press.containsMouse || (heart && on)
                                width: 24
                                height: 24
                                radius: 12
                                color: on ? Colors.accent : Colors.bg
                                scale: wanted ? (press.containsMouse ? 1.15 : 1) : 0
                                visible: scale > 0.01
                                Behavior on color { ColorAnimation { duration: Motion.quick } }
                                Behavior on scale { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop } }

                                Text {
                                    anchors.centerIn: parent
                                    text: button.heart ? "\uf004" : (button.on ? "\uf06e" : "\uf070")
                                    font.family: "Maple Mono NF"
                                    font.pixelSize: 11
                                    color: button.on ? Colors.accentText : Colors.fg
                                }

                                MouseArea {
                                    id: press
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: grid.mark(button.modelData, thumb.modelData)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
