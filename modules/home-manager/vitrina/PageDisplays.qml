import QtQuick
import "."

Column {
    id: root
    required property var host

    spacing: 20
    Component.onCompleted: host.refreshDisplays()
    // leaving the page is not a yes
    Component.onDestruction: host.revertScreen()

    /* a wrong choice can leave a screen black, so without a yes it goes back */
    Rectangle {
        visible: root.host.screenTrial !== null
        width: parent.width
        height: 60
        radius: Colors.cardRadius
        color: Colors.accent

        Text {
            x: 18
            anchors.verticalCenter: parent.verticalCenter
            text: "Keep this? It goes back in " + (root.host.screenTrial?.left ?? 0) + (root.host.screenTrial?.left === 1 ? " second" : " seconds")
            font.pixelSize: 14
            font.family: Look.boldFont
            font.weight: Font.Bold
            color: Colors.accentText
        }

        Row {
            anchors.right: parent.right
            anchors.rightMargin: 14
            height: parent.height
            spacing: 8

            PushButton { text: "Go back"; onClicked: root.host.revertScreen() }
            PushButton { text: "Keep"; onClicked: root.host.keepScreen() }
        }
    }

    Repeater {
        model: root.host.displaysList

        SetGroup {
            id: screen
            required property var modelData
            readonly property bool several: root.host.displaysList.length > 1
            readonly property var main: root.host.displaysList.find(d => d.isMain) ?? null

            title: (modelData.model.length > 0 ? modelData.model : modelData.name) + (several && modelData.isMain ? "  (main)" : "")

            Picker {
                host: root.host
                locked: root.host.screenLocked(screen.modelData, "mode")
                lockName: "frogix.screens.outputs"
                title: "Resolution"
                value: screen.modelData.mode
                empty: "Automatic"
                options: screen.modelData.modes
                onChosen: (key) => root.host.tryScreen(screen.modelData, { mode: key })
            }

            SetRow {
                locked: root.host.screenLocked(screen.modelData, "scale")
                lockName: "frogix.screens.outputs"
                title: "Size of everything"

                Choice {
                    cell: 58
                    options: {
                        const steps = [1, 1.25, 1.5, 1.75, 2]
                        const now = screen.modelData.scaleNumber
                        if (now > 0 && !steps.includes(now))
                            steps.push(now)
                        return steps.sort((a, b) => a - b).map(s => ({ key: s, label: Math.round(s * 100) + "%" }))
                    }
                    value: screen.modelData.scaleNumber
                    onChosen: (key) => root.host.tryScreen(screen.modelData, { scale: key })
                }
            }

            SetRow {
                locked: root.host.screenLocked(screen.modelData, "transform")
                lockName: "frogix.screens.outputs"
                title: "Rotation"

                Choice {
                    cell: 88
                    options: [{ key: "normal", label: "None" }, { key: "90", label: "Left" }, { key: "270", label: "Right" }, { key: "180", label: "Upside down" }]
                    value: screen.modelData.turned
                    onChosen: (key) => root.host.tryScreen(screen.modelData, { transform: key })
                }
            }

            SetRow {
                visible: screen.several && !screen.modelData.isMain && screen.main !== null
                locked: root.host.screenLocked(screen.modelData, "position")
                lockName: "frogix.screens"
                title: "Next to the main screen"

                Choice {
                    cell: 66
                    options: [{ key: "left", label: "Left" }, { key: "right", label: "Right" }, { key: "above", label: "Above" }, { key: "below", label: "Below" }]
                    value: {
                        const a = screen.modelData.at, b = screen.main?.at
                        if (!a || !b)
                            return ""
                        return a.x + a.width <= b.x ? "left" : (a.x >= b.x + b.width ? "right" : (a.y < b.y ? "above" : "below"))
                    }
                    onChosen: (key) => {
                        const a = screen.modelData.at, b = screen.main.at
                        root.host.tryScreen(screen.modelData, key === "left" ? { x: b.x - a.width, y: b.y } : (key === "right" ? { x: b.x + b.width, y: b.y }
                            : (key === "above" ? { x: b.x, y: b.y - a.height } : { x: b.x, y: b.y + b.height })))
                    }
                }
            }
        }
    }

    SetGroup {
        visible: root.host.brightAvailable
        title: "Brightness"

        SetRow {
            icon: "\uf185"
            title: Math.round(root.host.brightVal * 100) + "%"

            Slider {
                wheel: false
                width: 300
                value: root.host.brightVal
                onMoved: (v) => root.host.setBrightness(v)
            }
        }
    }

    SetGroup {
        title: "Night light"
        note: "Makes the screen warmer, which is easier on the eyes in the evening. Auto follows sunset and sunrise."

        SetRow {
            host: root.host
            pref: "daylight.nightLight"
            title: "Night light"

            Choice {
                cell: 64
                options: [{ key: "off", label: "Off" }, { key: "on", label: "On" }, { key: "auto", label: "Auto" }]
                value: root.host.nightMode
                onChosen: (key) => root.host.setNightMode(key)
            }
        }

        SetRow {
            host: root.host
            pref: "daylight.warmth"
            title: "Warmth"

            Slider {
                wheel: false
                width: 300
                muted: !root.host.nightLight
                step: 100 / 3500
                value: (6000 - root.host.nightTemp) / 3500
                onMoved: (v) => root.host.setNightTemp(6000 - v * 3500)
            }
        }
    }
}
