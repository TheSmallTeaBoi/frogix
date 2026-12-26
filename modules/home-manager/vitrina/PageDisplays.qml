import QtQuick
import "."

Column {
    id: root
    required property var host

    spacing: 20
    Component.onCompleted: host.refreshDisplays()

    SetGroup {
        visible: root.host.brightAvailable
        title: "Brightness"

        SetRow {
            icon: "\uf185"
            title: Math.round(root.host.brightVal * 100) + "%"

            Slider {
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
            title: "Night light"

            Choice {
                cell: 64
                options: [{ key: "off", label: "Off" }, { key: "on", label: "On" }, { key: "auto", label: "Auto" }]
                value: root.host.nightMode
                onChosen: (key) => root.host.setNightMode(key)
            }
        }

        SetRow {
            title: "Warmth"

            Slider {
                width: 300
                muted: !root.host.nightLight
                step: 100 / 3500
                value: (6000 - root.host.nightTemp) / 3500
                onMoved: (v) => root.host.setNightTemp(6000 - v * 3500)
            }
        }
    }

    SetGroup {
        title: root.host.displaysList.length === 1 ? "Screen" : "Screens"
        note: "Size, position and scale are set in your host configuration, under frogix.screens."

        Repeater {
            model: root.host.displaysList

            SetRow {
                required property var modelData
                icon: "\uf108"
                current: modelData.isMain
                title: (modelData.model.length > 0 ? modelData.model : modelData.name) + (modelData.isMain ? "  (main)" : "")
                note: [modelData.name, modelData.res, modelData.scale === "1.0\u00d7" ? "" : "scaled " + modelData.scale].filter(s => s.length > 0).join(", ")
            }
        }
    }
}
