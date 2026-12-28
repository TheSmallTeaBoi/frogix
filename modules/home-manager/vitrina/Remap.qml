import QtQuick
import Quickshell.Wayland
import "."

/* The keys and buttons of one device that do something else, through Input
   Remapper. Opens below its row like a Picker. */
Column {
    id: root

    required property var host
    required property var device       // one entry of `frogix-settings remap list`
    property bool open: false

    /* recording: first what is pressed, then what that should do */
    property int step: 0              // 0 not recording, 1 from, 2 to
    property var from: []
    property var held: []

    readonly property var actions: [
        { key: "BTN_SIDE", label: "Back" }, { key: "BTN_EXTRA", label: "Forward" },
        { key: "BTN_LEFT", label: "Left click" }, { key: "BTN_RIGHT", label: "Right click" }, { key: "BTN_MIDDLE", label: "Middle click" },
        { key: "KEY_PLAYPAUSE", label: "Play or pause" }, { key: "KEY_NEXTSONG", label: "Next track" }, { key: "KEY_PREVIOUSSONG", label: "Previous track" },
        { key: "KEY_VOLUMEUP", label: "Volume up" }, { key: "KEY_VOLUMEDOWN", label: "Volume down" }, { key: "KEY_MUTE", label: "Mute" },
        { key: "disable", label: "Nothing" }
    ]

    function record() {
        from = []
        held = []
        host.remap(["pause", device.device])
        step = 1
        catcher.forceActiveFocus()
    }

    function cancel() {
        if (step === 0)
            return
        step = 0
        host.remap(["resume", device.device])
    }

    function got(events) {
        held = []
        if (step === 1) {
            from = events
            step = 2
        } else if (step === 2) {
            finish(events)
        }
    }

    function finish(what) {
        step = 0
        host.remap(["add", device.device, JSON.stringify(from), JSON.stringify(what)])
    }

    // a locked screen or a closed window must not leave the remaps off
    Component.onDestruction: cancel()
    onOpenChanged: if (!open) cancel()

    width: parent ? parent.width : 0

    SetRow {
        clickable: true
        locked: root.device.locked
        lockName: "frogix.input.remaps"
        icon: ({ mouse: "\uf245", keyboard: "\uf11c", gamepad: "\uf11b" })[root.device.kind] ?? "\uf1e6"
        title: root.device.device.trim()
        note: root.device.maps.length === 0 ? "Works as it came" : (root.device.maps.length === 1 ? "1 remap" : root.device.maps.length + " remaps")
        onClicked: root.open = !root.open

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: !root.device.locked
            text: "\uf078"
            font.family: "Maple Mono NF"
            font.pixelSize: 10
            color: Colors.muted
            rotation: root.open ? 180 : 0
            Behavior on rotation { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.swell } }
        }
    }

    Item {
        width: parent.width
        // locked ones cannot be opened, but what they do is still worth seeing
        height: root.open || root.device.locked ? inner.height + 8 : 0
        visible: height > 0.5
        clip: true
        Behavior on height { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.glide } }

        Rectangle {
            id: inner
            x: 6
            width: parent.width - 12
            height: content.height + 12
            radius: Colors.controlRadius
            color: Colors.bg

            Column {
                id: content
                y: 6
                width: parent.width

                Repeater {
                    model: root.device.maps

                    Item {
                        id: line
                        required property var modelData
                        required property int index
                        width: content.width
                        height: 40

                        Text {
                            x: 14
                            width: parent.width * 0.42 - 14
                            anchors.verticalCenter: parent.verticalCenter
                            text: line.modelData.from
                            elide: Text.ElideRight
                            font.pixelSize: 13
                            color: Colors.fg
                        }

                        Text {
                            id: arrow
                            x: parent.width * 0.42
                            anchors.verticalCenter: parent.verticalCenter
                            text: "\uf061"
                            font.family: "Maple Mono NF"
                            font.pixelSize: 11
                            color: Colors.muted
                        }

                        Text {
                            anchors.left: arrow.right
                            anchors.leftMargin: 12
                            anchors.right: remove.left
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            text: line.modelData.to
                            elide: Text.ElideRight
                            font.pixelSize: 13
                            font.family: Look.boldFont
                            font.weight: Font.Bold
                            color: Colors.fg
                        }

                        PushButton {
                            id: remove
                            anchors.right: parent.right
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            // the others took work to set up, so they are only
                            // changed where they were made
                            visible: line.modelData.simple && !root.device.locked && root.step === 0
                            text: "Remove"
                            onClicked: root.host.remap(["remove", root.device.device, String(line.index)])
                        }
                    }
                }

                /* recording */
                Rectangle {
                    x: 6
                    width: parent.width - 12
                    height: root.step > 0 ? 84 : 0
                    visible: root.step > 0
                    radius: Math.max(0, Colors.controlRadius - 4)
                    color: Colors.card
                    border.width: 2
                    border.color: Colors.accent

                    Column {
                        anchors.centerIn: parent
                        width: parent.width - 28
                        spacing: 4

                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            text: root.step === 1 ? "Press the key or button to change" : "Got it. Now press what it should do"
                            font.pixelSize: 15
                            font.family: Look.boldFont
                            font.weight: Font.Bold
                            color: Colors.fg
                        }

                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            text: root.step === 1 ? "On " + root.device.device.trim() + ". For a mouse button, keep the pointer in this box." : "A key, a shortcut, or something from the list below"
                            elide: Text.ElideRight
                            font.pixelSize: 12
                            color: Colors.muted
                        }
                    }

                    MouseArea {
                        id: catcher
                        anchors.fill: parent
                        acceptedButtons: Qt.AllButtons
                        focus: root.step > 0

                        // evdev codes, which is what Input Remapper wants.
                        // Wayland's key codes are those plus 8, and Qt numbers
                        // the mouse buttons in the kernel's order
                        readonly property var modifiers: [29, 42, 54, 56, 97, 100, 125, 126]

                        Keys.onPressed: (event) => {
                            event.accepted = true
                            const code = event.nativeScanCode - 8
                            if (event.isAutoRepeat || code <= 0)
                                return
                            if (modifiers.includes(code))
                                root.held = root.held.concat([[1, code]])
                            else
                                root.got(root.held.concat([[1, code]]))
                        }
                        Keys.onReleased: (event) => {
                            event.accepted = true
                            // a modifier let go on its own was the key meant
                            if (!event.isAutoRepeat && root.held.some(h => h[1] === event.nativeScanCode - 8))
                                root.got(root.held)
                        }
                        onPressed: (mouse) => {
                            let code = 0x110 + Math.round(Math.log2(mouse.button))
                            if (root.host.pref("input.mouse.leftHanded") === true && code < 0x112)
                                code = code === 0x110 ? 0x111 : 0x110
                            // the main click works the buttons around here
                            if (code !== 0x110)
                                root.got(root.held.concat([[1, code]]))
                        }
                        onWheel: (wheel) => {
                            const across = Math.abs(wheel.angleDelta.x) > Math.abs(wheel.angleDelta.y)
                            const turn = across ? -wheel.angleDelta.x : wheel.angleDelta.y
                            if (root.step !== 1 || Math.abs(turn) < 60)
                                return
                            const natural = root.host.pref("input.mouse.naturalScroll") === true ? -1 : 1
                            root.got(root.held.concat([[2, across ? 6 : 8, turn * natural > 0 ? 1 : -1]]))
                        }
                    }

                    // otherwise niri keeps its own shortcuts to itself
                    ShortcutInhibitor {
                        window: root.host.settingsWindow
                        enabled: root.step > 0
                    }
                }

                Picker {
                    visible: root.step === 2
                    title: "Or choose"
                    empty: "Clicks, media, nothing"
                    options: root.actions
                    onChosen: (key) => root.finish(key)
                }

                Picker {
                    visible: root.step === 0 && !root.device.locked && root.device.presets.length > 0
                    title: "Preset"
                    empty: "Off"
                    value: root.device.preset ?? ""
                    options: [{ key: "", label: "Off" }].concat(root.device.presets.map(p => ({ key: p, label: p })))
                    onChosen: (key) => root.host.remap(["use", root.device.device, key])
                }

                Item {
                    visible: !root.device.locked
                    width: parent.width
                    height: 44

                    Row {
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 8

                        PushButton { visible: root.step > 0; text: "Cancel"; onClicked: root.cancel() }
                        PushButton { visible: root.step === 0; text: "Open Input Remapper"; onClicked: root.host.launchDetached(["input-remapper-gtk"]) }
                        PushButton { visible: root.step === 0; text: "Add a remap"; onClicked: root.record() }
                    }
                }
            }
        }
    }
}
