import QtQuick
import Quickshell
import Quickshell.Io
import "."

/* USB sticks, SD cards and external disks: a row each, with a way to open it
   and a way to take it out safely. Announces new ones. The work is done by
   vitrina-drives (vitrina.nix). */
Column {
    id: root

    property var drives: []
    property var known: null   // paths seen before; null until the first look
    property string busy: ""   // path being ejected

    signal opened()

    visible: drives.length > 0
    spacing: 8

    function took(text) {
        let list = []
        try {
            list = JSON.parse(text) || []
        } catch (e) {
            return
        }
        if (known !== null)
            for (const d of list)
                if (!known.includes(d.path))
                    Quickshell.execDetached(["vitrina-drives", "announce", d.path, d.name])
        known = list.map(d => d.path)
        drives = list
        if (!known.includes(busy))
            busy = ""
    }

    Process {
        id: look
        command: ["vitrina-drives", "list"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: root.took(this.text)
        }
    }

    Process {
        command: ["vitrina-drives", "watch"]
        running: true
        stdout: SplitParser {
            onRead: soon.restart()
        }
    }

    // one stick is a burst of events, and its name comes last
    Timer {
        id: soon
        interval: 700
        onTriggered: look.running = true
    }

    Process {
        id: eject
        onExited: (code) => {
            if (code !== 0)
                root.busy = ""
            soon.restart()
        }
    }

    Repeater {
        model: root.drives

        Rectangle {
            id: drive
            required property var modelData
            readonly property bool leaving: root.busy === modelData.path
            width: root.width
            height: 56
            radius: Colors.cardRadius
            color: open.containsMouse ? Colors.cardHover : Colors.card
            Behavior on color { ColorAnimation { duration: Motion.quick } }

            MouseArea {
                id: open
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    Quickshell.execDetached(["vitrina-drives", "open", drive.modelData.path])
                    root.opened()
                }
            }

            Text {
                id: glyph
                x: 18
                anchors.verticalCenter: parent.verticalCenter
                text: "\uf287"
                font.family: "Maple Mono NF"
                font.pixelSize: 18
                color: Colors.accent
            }

            Column {
                anchors.left: glyph.right
                anchors.leftMargin: 14
                anchors.right: out.left
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter

                Text {
                    width: parent.width
                    text: drive.modelData.name
                    elide: Text.ElideRight
                    font.pixelSize: 14
                    font.family: Look.boldFont
                    font.weight: Font.Bold
                    color: Colors.fg
                }

                Text {
                    text: drive.leaving ? "Finishing up, don't unplug it yet" : drive.modelData.size
                    font.pixelSize: 12
                    color: Colors.muted
                }
            }

            Rectangle {
                id: out
                anchors.right: parent.right
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                width: 34
                height: 34
                radius: 17
                color: outHover.containsMouse ? Colors.accent : "transparent"
                opacity: drive.leaving ? 0.4 : 1
                Behavior on color { ColorAnimation { duration: Motion.quick } }

                Text {
                    anchors.centerIn: parent
                    text: "\uf052"
                    font.family: "Maple Mono NF"
                    font.pixelSize: 14
                    color: outHover.containsMouse ? Colors.accentText : Colors.fg
                }

                MouseArea {
                    id: outHover
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: root.busy === ""
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.busy = drive.modelData.path
                        eject.command = ["vitrina-drives", "eject", drive.modelData.path]
                        eject.running = true
                    }
                }
            }
        }
    }
}
