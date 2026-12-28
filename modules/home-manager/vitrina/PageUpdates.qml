import QtQuick
import "."

/* What is new, installing it, and the way back. */
Column {
    id: root
    required property var host

    readonly property var info: host.updates
    readonly property var job: host.updateJob
    readonly property bool busy: job.running === true

    spacing: 20
    Component.onCompleted: host.refreshUpdates(Date.now() / 1000 - (info.checked ?? 0) > 3600)

    function when(seconds) {
        const days = Math.floor((new Date().setHours(0, 0, 0, 0) - new Date(seconds * 1000).setHours(0, 0, 0, 0)) / 86400000)
        const clock = Qt.formatTime(new Date(seconds * 1000), "HH:mm")
        if (days <= 0)
            return "Today at " + clock
        return days === 1 ? "Yesterday at " + clock : (days < 30 ? days + " days ago" : Qt.formatDate(new Date(seconds * 1000), "d MMMM yyyy"))
    }

    /* the changelog is written for a terminal: join its wrapped lines */
    function plain(text) {
        return text.replace(/\*\*(.+?)\*\*/g, "$1").replace(/\n(?!\s*- |\n)\s*/g, " ").replace(/^\s*- /gm, "\u2022  ").replace(/`/g, "")
    }

    Rectangle {
        width: parent.width
        height: body.height + 36
        radius: Colors.cardRadius
        color: Colors.card

        Column {
            id: body
            x: 18
            y: 18
            width: parent.width - 36
            spacing: 14

            Item {
                width: parent.width
                height: Math.max(words.height, 32)

                Column {
                    id: words
                    width: parent.width - buttons.width - 16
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
                            if (root.info.found === false)
                                return "No configuration found"
                            if (root.info.behind > 0)
                                return "An update is ready"
                            return root.info.restart ? "Restart to finish updating" : "You are up to date"
                        }
                    }

                    Text {
                        width: parent.width
                        wrapMode: Text.Wrap
                        font.pixelSize: 12
                        color: Colors.muted
                        visible: text.length > 0
                        text: {
                            if (root.busy)
                                return root.job.total ? root.job.done + " of " + root.job.total + " parts. You can close this window." : "You can close this window."
                            if (root.host.updateAsked && root.job.message && !root.job.good)
                                return root.job.message
                            if (root.info.found === false)
                                return "Updates need your frogix folder at " + root.info.repo
                            if (root.info.error)
                                return root.info.error
                            return root.host.checkingUpdates ? "Looking for updates" : (root.info.checked > 0 ? "Last checked: " + root.when(root.info.checked) : "")
                        }
                    }
                }

                Row {
                    id: buttons
                    anchors.right: parent.right
                    height: 32
                    spacing: 8
                    visible: !root.busy && root.info.found !== false

                    PushButton {
                        text: "Check"
                        enabled: !root.host.checkingUpdates
                        onClicked: root.host.refreshUpdates(true)
                    }

                    PushButton {
                        visible: (root.info.behind ?? 0) > 0
                        primary: true
                        text: "Update"
                        onClicked: root.host.startUpdate(["frogix"])
                    }

                    PushButton {
                        visible: root.info.restart === true && !((root.info.behind ?? 0) > 0)
                        primary: true
                        text: "Restart"
                        onClicked: root.host.restartComputer()
                    }
                }
            }

            /* a real share while it is known, a wandering piece otherwise */
            Rectangle {
                id: track
                readonly property bool known: (root.job.part ?? -1) >= 0
                visible: root.busy
                width: parent.width
                height: 6
                radius: 3
                color: Colors.bg
                clip: true

                Rectangle {
                    id: fill
                    height: parent.height
                    radius: 3
                    color: Colors.accent
                    width: track.known ? Math.max(6, track.width * root.job.part) : track.width * 0.25
                    x: track.known ? 0 : wander.at * (track.width - width)
                    Behavior on width { NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.glide } }
                }

                SequentialAnimation {
                    id: wander
                    property real at: 0
                    running: track.visible && !track.known
                    loops: Animation.Infinite
                    NumberAnimation { target: wander; property: "at"; from: 0; to: 1; duration: 900; easing.type: Easing.InOutSine }
                    NumberAnimation { target: wander; property: "at"; from: 1; to: 0; duration: 900; easing.type: Easing.InOutSine }
                }
            }
        }
    }

    SetGroup {
        visible: !root.busy && (root.info.news ?? []).length > 0
        title: "What is new"

        Repeater {
            model: root.info.news ?? []

            Column {
                id: entry
                required property var modelData
                x: 12
                width: parent ? parent.width - 24 : 0
                topPadding: 10
                bottomPadding: 10
                spacing: 6

                Text {
                    width: parent.width
                    text: entry.modelData.title.replace(/^\S+ \u2014 /, "")
                    wrapMode: Text.Wrap
                    font.pixelSize: 14
                    font.family: Look.boldFont
                    font.weight: Font.Bold
                    color: Colors.fg
                }

                Text {
                    width: parent.width
                    text: root.plain(entry.modelData.text)
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    lineHeight: 1.25
                    font.pixelSize: 13
                    color: Colors.muted
                }
            }
        }
    }

    SetGroup {
        visible: !root.busy && root.info.found !== false

        SetRow {
            visible: root.info.canPackages === true
            title: "Apps and system packages"
            note: root.info.packages > 0 ? "From " + Qt.formatDate(new Date(root.info.packages * 1000), "d MMMM yyyy") : ""

            PushButton {
                text: "Update packages"
                onClicked: root.host.startUpdate(["packages"])
            }
        }

        SetRow {
            title: "Your configuration"
            note: "Use the changes you made in " + (root.info.repo ?? "")

            PushButton {
                text: "Apply"
                onClicked: root.host.startUpdate(["rebuild"])
            }
        }
    }

    SetGroup {
        visible: !root.busy && (root.info.versions ?? []).length > 1
        title: "Earlier versions"
        note: "Going back keeps your files. You can also pick a version while the computer starts: hold Space."

        Repeater {
            model: root.info.versions ?? []

            SetRow {
                id: version
                required property var modelData
                current: modelData.current
                title: root.when(modelData.made)
                note: modelData.current ? "In use" : "Version " + modelData.number

                PushButton {
                    visible: !version.modelData.current
                    text: "Go back to this"
                    onClicked: root.host.startUpdate(["restore", String(version.modelData.number)])
                }
            }
        }
    }
}
