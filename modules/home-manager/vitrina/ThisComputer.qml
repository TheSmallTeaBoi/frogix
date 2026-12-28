import QtQuick
import "."

/* What this computer is and how it is doing, in words before numbers. */
Column {
    id: root

    property int cpu: 0            // percent
    property int ram: 0
    property string temp: "-"
    property var about: ({})

    signal details()

    readonly property var disks: about.disks ?? []

    Health {
        id: health
        about: root.about
        cpu: root.cpu
        ram: root.ram
        temp: root.temp
    }

    spacing: 14

    function size(bytes) {
        const units = ["B", "KB", "MB", "GB", "TB"]
        let i = 0
        while (bytes >= 1000 && i < 4) {
            bytes /= 1024
            i++
        }
        return (bytes >= 10 || i === 0 ? Math.round(bytes) : bytes.toFixed(1)) + " " + units[i]
    }

    function since(s) {
        const d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60)
        const n = (v, w) => v + " " + w + (v === 1 ? "" : "s")
        return d > 0 ? n(d, "day") + ", " + n(h, "hour") : (h > 0 ? n(h, "hour") + ", " + n(m, "minute") : n(m, "minute"))
    }

    component Meter: Column {
        id: meter
        property string label: ""
        property string value: ""
        property real level: 0
        property real limit: 0.92
        width: parent.width
        spacing: 6

        Item {
            width: parent.width
            height: 17

            Text {
                text: meter.label
                font.pixelSize: 13
                color: Colors.fg
            }

            Text {
                anchors.right: parent.right
                text: meter.value
                font.pixelSize: 13
                color: Colors.muted
            }
        }

        Rectangle {
            width: parent.width
            height: 6
            radius: 3
            color: Colors.cardHover

            Rectangle {
                width: Math.max(6, parent.width * Math.min(1, meter.level))
                height: 6
                radius: 3
                color: meter.level >= meter.limit ? Colors.danger : Colors.accent
                Behavior on width { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.glide } }
                Behavior on color { ColorAnimation { duration: Motion.quick } }
            }
        }
    }

    component Fact: Item {
        id: fact
        property string label: ""
        property string value: ""
        visible: value.length > 0
        width: parent.width
        height: 20

        Text {
            id: factLabel
            text: fact.label
            font.pixelSize: 13
            color: Colors.muted
        }

        Text {
            anchors.right: parent.right
            width: parent.width - factLabel.implicitWidth - 16
            horizontalAlignment: Text.AlignRight
            elide: Text.ElideRight
            text: fact.value
            font.pixelSize: 13
            color: Colors.fg
        }
    }

    component Card: Rectangle {
        default property alias content: inner.data
        width: parent.width
        height: inner.implicitHeight + 28
        radius: Colors.cardRadius
        color: Colors.card

        Column {
            id: inner
            x: 16
            y: 14
            width: parent.width - 32
            spacing: 12
        }
    }

    Column {
        x: 8
        width: parent.width - 16

        Text {
            text: root.about.name ?? ""
            font.pixelSize: 24
            font.family: Look.boldFont
            font.weight: Font.Black
            color: Colors.accent
        }

        Text {
            text: health.verdict + (root.about.up ? ", on for " + root.since(root.about.up) : "")
            font.pixelSize: 13
            color: health.trouble ? Colors.danger : Colors.muted
        }
    }

    Card {
        Meter {
            label: "Processor"
            value: root.cpu + "% busy" + (root.temp !== "-" ? ", " + root.temp + "\u00b0" : "")
            level: root.cpu / 100
            limit: 2 // being busy is not a problem
        }

        Meter {
            label: "Memory"
            value: root.about.memory ? root.size(root.about.memory * (1 - root.ram / 100)) + " free of " + root.size(root.about.memory) : root.ram + "%"
            level: root.ram / 100
        }

        Repeater {
            model: root.disks

            Meter {
                required property var modelData
                label: modelData.system ? "System disk" : modelData.name
                value: root.size(modelData.free) + " free of " + root.size(modelData.total)
                level: 1 - modelData.free / modelData.total
                limit: 0.93
            }
        }
    }

    Card {
        Fact { label: "Processor"; value: root.about.processor ?? "" }
        Fact { label: "Graphics"; value: root.about.graphics ?? "" }
        Fact { label: "System"; value: root.about.system ?? "" }
    }

    Rectangle {
        width: parent.width
        height: 40
        radius: Colors.controlRadius
        color: moreHover.containsMouse ? Colors.cardHover : Colors.card
        scale: moreHover.pressed ? 0.97 : 1
        Behavior on color { ColorAnimation { duration: Motion.quick } }
        Behavior on scale { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop } }

        Text {
            anchors.centerIn: parent
            text: "See what's running"
            font.pixelSize: 13
            font.family: Look.boldFont
            font.weight: Font.Bold
            color: Colors.fg
        }

        MouseArea {
            id: moreHover
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.details()
        }
    }
}
