import QtQuick
import Quickshell
import Quickshell.Io
import "."

/* Month calendar, opened from the island clock (see shell.qml). Rendered as
   bare content inside the island's morphing pill, which supplies the card
   chrome. It follows today until the user pages away, and shares the pywal
   palette through the Colors singleton. */
Item {
    id: root

    implicitWidth: 280
    implicitHeight: weatherLoaded ? 296 : 264

    property bool weatherLoaded: false
    property string weatherTemp: ""
    property string weatherIcon: "\uf0c2"
    property string weatherDesc: ""

    function weatherMeta(code) {
        if (code === 0)
            return { icon: "\uf185", desc: "Clear" }
        if (code <= 2)
            return { icon: "\uf6c4", desc: "Partly cloudy" }
        if (code === 3)
            return { icon: "\uf0c2", desc: "Overcast" }
        if (code === 45 || code === 48)
            return { icon: "\uf75f", desc: "Fog" }
        if (code >= 51 && code <= 57)
            return { icon: "\uf73d", desc: "Drizzle" }
        if ((code >= 61 && code <= 67) || (code >= 80 && code <= 82))
            return { icon: "\uf740", desc: "Rain" }
        if ((code >= 71 && code <= 77) || (code >= 85 && code <= 86))
            return { icon: "\uf2dc", desc: "Snow" }
        if (code >= 95)
            return { icon: "\uf0e7", desc: "Storm" }
        return { icon: "\uf0c2", desc: "Cloudy" }
    }

    Process {
        id: weatherProc
        command: ["curl", "-fsS", "--max-time", "4", "https://api.open-meteo.com/v1/forecast?latitude=-31.42&longitude=-64.18&current=temperature_2m,weather_code&timezone=auto"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const data = JSON.parse(this.text)
                    if (!data || !data.current)
                        return
                    const t = Math.round(data.current.temperature_2m)
                    const meta = root.weatherMeta(data.current.weather_code)
                    root.weatherTemp = t + "\u00b0C"
                    root.weatherIcon = meta.icon
                    root.weatherDesc = meta.desc
                    root.weatherLoaded = true
                } catch (e) {
                    // keep previous reading on transient network error
                }
            }
        }
    }

    Timer {
        interval: 1800000
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: {
            if (!weatherProc.running)
                weatherProc.running = true
        }
    }

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    readonly property int cellW: 36
    readonly property int cellH: 30

    property int viewYear: clock.date.getFullYear()
    property int viewMonth: clock.date.getMonth()

    readonly property var days: {
        const y = viewYear
        const m = viewMonth
        const first = (new Date(y, m, 1).getDay() + 6) % 7
        const today = clock.date
        const out = []
        for (let i = 0; i < 42; i++) {
            const d = new Date(y, m, i - first + 1)
            out.push({
                label: d.getDate(),
                inMonth: d.getMonth() === m,
                isToday: d.toDateString() === today.toDateString(),
                weekend: d.getDay() === 0 || d.getDay() === 6
            })
        }
        return out
    }

    function shift(delta) {
        const d = new Date(viewYear, viewMonth + delta, 1)
        viewYear = d.getFullYear()
        viewMonth = d.getMonth()
    }

    function goToday() {
        viewYear = clock.date.getFullYear()
        viewMonth = clock.date.getMonth()
    }

    Item {
        id: header
        x: 12
        y: 10
        width: parent.width - 24
        height: 26

        Text {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: Qt.formatDate(new Date(root.viewYear, root.viewMonth, 1), "MMMM yyyy")
            color: Colors.fg
            font.pixelSize: 13
            font.weight: Font.DemiBold
        }

        Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: 4

            Repeater {
                model: [
                    {
                        glyph: "\uf060",
                        action: "prev"
                    },
                    {
                        glyph: "\uf2bb",
                        action: "today"
                    },
                    {
                        glyph: "\uf061",
                        action: "next"
                    }
                ]

                delegate: Rectangle {
                    required property var modelData
                    width: 24
                    height: 24
                    radius: 7
                    color: navHover.containsMouse ? Colors.alpha(Colors.fg, "12") : "transparent"

                    Behavior on color {
                        ColorAnimation {
                            duration: 120
                        }
                    }

                    Text {
                        anchors.centerIn: parent
                        text: modelData.glyph
                        font.family: "Maple Mono NF"
                        font.pixelSize: 11
                        color: navHover.containsMouse ? Colors.accent : Colors.muted

                        Behavior on color {
                            ColorAnimation {
                                duration: 120
                            }
                        }
                    }

                    MouseArea {
                        id: navHover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (modelData.action === "prev")
                                root.shift(-1)
                            else if (modelData.action === "next")
                                root.shift(1)
                            else
                                root.goToday()
                        }
                    }
                }
            }
        }
    }

    Row {
        id: weekRow
        x: (root.width - width) / 2
        y: header.y + header.height + 6
        spacing: 0

        Repeater {
            model: ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"]

            delegate: Text {
                required property var modelData
                width: root.cellW
                horizontalAlignment: Text.AlignHCenter
                text: modelData
                color: Colors.muted
                font.pixelSize: 10
                font.weight: Font.DemiBold
            }
        }
    }

    Rectangle {
        id: weekDivider
        x: 12
        y: weekRow.y + weekRow.height + 4
        width: parent.width - 24
        height: 1
        color: Colors.alpha(Colors.fg, "12")
    }

    Grid {
        id: grid
        x: (root.width - width) / 2
        y: weekDivider.y + weekDivider.height + 4
        columns: 7
        spacing: 0

        Repeater {
            model: root.days

            delegate: Item {
                required property var modelData
                width: root.cellW
                height: root.cellH

                Rectangle {
                    anchors.centerIn: parent
                    width: 28
                    height: 28
                    radius: 9
                    color: modelData.isToday ? Colors.accent : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: modelData.label
                        font.pixelSize: 11
                        font.weight: modelData.isToday ? Font.Bold : Font.Normal
                        color: modelData.isToday ? Colors.bg : (modelData.inMonth ? (modelData.weekend ? Colors.muted : Colors.fg) : Colors.alpha(Colors.muted, "66"))
                    }
                }
            }
        }
    }

    Rectangle {
        id: weatherDivider
        visible: root.weatherLoaded
        x: 12
        y: grid.y + grid.implicitHeight + 6
        width: parent.width - 24
        height: 1
        color: Colors.alpha(Colors.fg, "12")
    }

    Item {
        visible: root.weatherLoaded
        x: 12
        y: weatherDivider.y + 8
        width: parent.width - 24
        height: 22

        Row {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: 7

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.weatherIcon
                font.family: "Maple Mono NF"
                font.pixelSize: 12
                color: Colors.accent
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.weatherTemp
                font.pixelSize: 12
                font.weight: Font.DemiBold
                color: Colors.fg
            }
        }

        Text {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: root.weatherDesc
            font.pixelSize: 11
            color: Colors.muted
        }
    }
}
