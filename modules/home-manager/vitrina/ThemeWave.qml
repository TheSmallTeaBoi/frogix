import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "."

/* Changes the theme of the whole desktop at once.

   Every app recolours in its own time and way, and few can animate it. So
   set-wal prepares the palette on the side and hands over here: each screen
   is covered with a picture of itself, `command` recolours everything behind
   it, and the old picture is wiped away by one circle that crosses all
   screens. A change nobody asked for (the wallpaper timer, sunset) fades.

   Clicks and keys go through the picture. A screen showing a fullscreen
   window is left alone, so games and videos never freeze. */
Scope {
    id: root

    required property var mainScreen
    required property var workspaces      // shell.wsByOutput

    property string phase: "idle"         // idle, capture, apply, reveal
    readonly property bool busy: phase !== "idle"
    property string command: ""
    property bool fading: false
    property var queued: null
    property var covered: []
    property int captured: 0
    property point origin
    property real reach: 0
    property real progress: 0
    property var hint: null

    readonly property real feather: 110

    /* where the next change should start, in coordinates shared by all screens */
    function startFrom(x, y) {
        hint = { x: x, y: y, at: Date.now() }
    }

    /* the same for a point in a window, whose place only niri knows */
    function startFromWindow(title, x, y) {
        hint = { title: title, x: x, y: y, at: Date.now() }
    }

    function place(point, list) {
        if (!point || Date.now() - point.at >= 4000)
            return null
        if (!point.title)
            return point
        const win = list.find(w => w.title === point.title)
        const at = win && win.layout ? win.layout.tile_pos_in_workspace_view : null
        const s = win ? Quickshell.screens.find(s => workspaces[s.name] && workspaces[s.name].list.some(w => w.id === win.workspace_id)) : null
        return at && s ? { x: s.x + at[0] + x0(win) + point.x, y: s.y + at[1] + y0(win) + point.y } : null
    }

    function x0(win) { return win.layout.window_offset_in_tile ? win.layout.window_offset_in_tile[0] : 0 }
    function y0(win) { return win.layout.window_offset_in_tile ? win.layout.window_offset_in_tile[1] : 0 }

    function run(style, cmd) {
        if (busy) {
            queued = { style: style, command: cmd } // only the latest matters
            return
        }
        command = cmd
        fading = style === "fade"
        captured = 0
        progress = 0
        phase = "capture"
        windows.running = true
        failsafe.restart()
    }

    function cover(list) {
        if (phase !== "capture")
            return
        const free = Quickshell.screens.filter(s => {
            const ws = workspaces[s.name] ? workspaces[s.name].list.find(w => w.active) : null
            return !ws || !list.some(w => w.workspace_id === ws.id && w.layout && w.layout.window_size
                && w.layout.window_size[0] >= s.width && w.layout.window_size[1] >= s.height)
        })
        const from = place(hint, list)
        origin = from ? Qt.point(from.x, from.y)
                      : (mainScreen ? Qt.point(mainScreen.x + mainScreen.width / 2, mainScreen.y + Colors.barHeight / 2) : Qt.point(0, 0))
        hint = null
        let far = 0
        for (const s of free)
            for (const c of [[s.x, s.y], [s.x + s.width, s.y], [s.x, s.y + s.height], [s.x + s.width, s.y + s.height]])
                far = Math.max(far, Math.hypot(c[0] - origin.x, c[1] - origin.y))
        reach = far
        covered = free
        if (free.length === 0)
            apply()
        else
            captureLimit.restart()
    }

    function apply() {
        if (phase !== "capture")
            return
        captureLimit.stop()
        phase = "apply"
        Colors.snap = true
        // no picture to show (some drivers can't capture): let niri hold and
        // cross-fade the screen instead of flashing every app's change
        if (covered.length > 0 && captured === 0)
            hold.running = true
        else
            applier.running = true
    }

    function reveal() {
        if (phase !== "apply")
            return
        phase = "reveal"
        sweep.restart()
    }

    function finish() {
        sweep.stop()
        failsafe.stop()
        covered = []
        Colors.snap = false
        phase = "idle"
        if (queued) {
            const q = queued
            queued = null
            run(q.style, q.command)
        }
    }

    Process {
        id: windows
        command: ["niri", "msg", "--json", "windows"]
        stdout: StdioCollector {
            onStreamFinished: {
                let list = []
                try {
                    list = JSON.parse(this.text) || []
                } catch (e) {
                    // no compositor answer: treat every screen as free
                }
                root.cover(list)
            }
        }
    }

    Process {
        id: hold
        command: ["niri", "msg", "action", "do-screen-transition", "--delay-ms", "400"]
        onExited: applier.running = true
    }

    Process {
        id: applier
        command: [root.command]
        onExited: settle.restart()
    }

    // a screen that is off never delivers its picture
    Timer { id: captureLimit; interval: 300; onTriggered: root.apply() }
    // the picture has to be on screen before anything changes behind it
    Timer { id: shown; interval: 50; onTriggered: root.apply() }
    // apps are told by now; this is for them to redraw
    Timer { id: settle; interval: 180; onTriggered: root.reveal() }
    // whatever goes wrong, never leave a picture over the screen
    Timer { id: failsafe; interval: 6000; onTriggered: root.finish() }

    NumberAnimation {
        id: sweep
        target: root
        property: "progress"
        from: 0
        to: 1
        duration: root.fading ? Motion.fadeOver : Motion.wave
        easing.type: Easing.BezierSpline
        easing.bezierCurve: Motion.sweep
        onFinished: root.finish()
    }

    Variants {
        model: root.covered

        PanelWindow {
            id: cover
            required property var modelData
            screen: modelData
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            exclusiveZone: -1
            color: "transparent"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "vitrina-theme"
            mask: Region {}

            ScreencopyView {
                id: picture
                anchors.fill: parent
                captureSource: cover.modelData
                live: false
                onHasContentChanged: {
                    if (hasContent && ++root.captured >= root.covered.length)
                        shown.restart()
                }
            }

            ShaderEffectSource {
                id: still
                sourceItem: picture
                hideSource: true
                anchors.fill: parent
                visible: false
            }

            ShaderEffect {
                anchors.fill: parent
                visible: picture.hasContent
                fragmentShader: "shaders/wave.frag.qsb"

                property var source: still
                property size size: Qt.size(width, height)
                property point origin: Qt.point(root.origin.x - cover.modelData.x, root.origin.y - cover.modelData.y)
                property real feather: root.feather
                property real radius: -root.feather + (root.reach + root.feather) * root.progress
                property real fade: root.fading ? root.progress : -1
                property color glow: Colors.accent
            }
        }
    }
}
