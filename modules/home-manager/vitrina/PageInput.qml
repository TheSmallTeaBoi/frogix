import QtQuick
import "."

Column {
    id: root
    required property var host

    spacing: 20
    Component.onCompleted: {
        host.refreshLists()
        host.remap([])
    }

    component Speed: SetRow {
        id: speed
        host: root.host
        title: "Pointer speed"

        Slider {
            wheel: false
            width: 260
            step: 0.05
            value: (speed.host.pref(speed.pref) + 1) / 2
            onMoved: (v) => speed.host.setPref(speed.pref, Math.round((v * 2 - 1) * 20) / 20)
        }
    }

    SetGroup {
        title: "Mouse"

        Speed { pref: "input.mouse.speed" }
        PrefToggle { host: root.host; pref: "input.mouse.acceleration"; title: "Acceleration"; note: "The pointer goes further when you move faster" }
        PrefToggle { host: root.host; pref: "input.mouse.naturalScroll"; title: "Natural scrolling"; note: "Move the page instead of the view" }
        PrefToggle { host: root.host; pref: "input.mouse.leftHanded"; title: "Left-handed"; note: "Swap the left and right buttons" }
        PrefToggle { host: root.host; pref: "input.focusFollowsMouse"; title: "Pointing selects a window"; note: "Otherwise you click it first" }
    }

    SetGroup {
        visible: root.host.hasTouchpad
        title: "Touchpad"

        Speed { pref: "input.touchpad.speed" }
        PrefToggle { host: root.host; pref: "input.touchpad.tap"; title: "Tap to click" }
        PrefToggle { host: root.host; pref: "input.touchpad.naturalScroll"; title: "Natural scrolling"; note: "Move the page instead of the view" }
        PrefToggle { host: root.host; pref: "input.touchpad.ignoreWhileTyping"; title: "Ignore while typing" }
    }

    SetGroup {
        title: "Keyboard"

        Picker {
            host: root.host
            pref: "input.keyboard.layout"
            title: "Layout"
            empty: String(value ?? "")
            options: root.host.lists.layouts.map(l => ({ key: l[0], label: l[1] }))
        }

        SetRow {
            host: root.host
            pref: "input.keyboard.capsLock"
            title: "Caps Lock key"

            Choice {
                cell: 78
                options: [{ key: "normal", label: "Caps Lock" }, { key: "ctrl", label: "Ctrl" }, { key: "escape", label: "Escape" }]
                value: root.host.pref("input.keyboard.capsLock")
                onChosen: (key) => root.host.setPref("input.keyboard.capsLock", key)
            }
        }

        SetRow {
            host: root.host
            pref: "input.keyboard.repeatDelay"
            title: "Wait before repeating"

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.host.pref("input.keyboard.repeatDelay") + " ms"
                font.pixelSize: 12
                color: Colors.muted
            }

            Slider {
                wheel: false
                width: 220
                step: 0.025
                value: (root.host.pref("input.keyboard.repeatDelay") - 100) / 800
                onMoved: (v) => root.host.setPref("input.keyboard.repeatDelay", Math.round((100 + v * 800) / 20) * 20)
            }
        }

        SetRow {
            host: root.host
            pref: "input.keyboard.repeatRate"
            title: "Repeat speed"

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.host.pref("input.keyboard.repeatRate") + " a second"
                font.pixelSize: 12
                color: Colors.muted
            }

            Slider {
                wheel: false
                width: 220
                step: 0.05
                value: (root.host.pref("input.keyboard.repeatRate") - 5) / 95
                onMoved: (v) => root.host.setPref("input.keyboard.repeatRate", Math.round(5 + v * 95))
            }
        }
    }

    SetGroup {
        visible: root.host.hasRemapper && root.host.remaps.length > 0
        title: "Remapped keys and buttons"
        note: root.host.remapError.length > 0 ? root.host.remapError : "Make a key or button do something else, separately for each device."

        Repeater {
            // by name, so that a change does not close the one being edited
            model: root.host.remaps.map(d => d.device)

            Remap {
                required property string modelData
                host: root.host
                device: root.host.remaps.find(d => d.device === modelData) ?? { device: modelData, kind: "other", preset: null, presets: [], locked: true, maps: [] }
            }
        }
    }
}
