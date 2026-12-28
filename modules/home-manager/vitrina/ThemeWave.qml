import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "."

/* Changes the theme of the whole desktop at once with a glowing refractive
   circular wave (shaders/wave.frag.qsb) across all non-fullscreen screens.

   set-wal prepares the palette, GTK/icon themes, and pre-decoded wallpaper
   off-screen first. Once the screen snapshot is captured, we apply the new
   palette behind the overlay, wait for rice-apply to finish (capped so a slow
   hook can never freeze the screen) plus a brief settle beat for Qt, GTK and
   Electron apps to commit their repainted frames, and then wipe the old
   picture away in one wave.

   Automatic changes (shuffle timer, sunrise/sunset, login) bypass ThemeWave
   entirely via RICE_STYLE=fade. A screen showing a fullscreen window is left
   alone so games and videos never freeze. */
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
        if (busy || applier.running) {
            queued = { style: style, command: cmd } // only the latest matters
            return
        }
        command = cmd
        fading = (style === "fade" || Motion.calm)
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
        shown.stop()
        phase = "apply"
        Colors.snap = true
        // no picture to show (some drivers can't capture): let niri hold and
        // cross-fade the screen instead of flashing every app's change
        if (covered.length > 0 && captured === 0) {
            hold.running = true
        } else {
            launchApplier()
            if (covered.length === 0) {
                finish()
            } else {
                // Wait for rice-apply (onExited -> settle) so Qt, GTK and
                // Electron apps finish repainting behind the cover; cap the
                // wait so a stuck hook can never freeze the screen.
                revealCap.restart()
            }
        }
    }

    function launchApplier() {
        applier.command = ["env", "RICE_STYLE=wave", root.command]
        applier.running = true
    }

    function reveal() {
        if (phase !== "apply")
            return
        revealCap.stop()
        settle.stop()
        phase = "reveal"
        sweep.restart()
    }

    function flushQueue() {
        if (busy || applier.running || !queued)
            return
        const q = queued
        queued = null
        run(q.style, q.command)
    }

    function finish() {
        sweep.stop()
        shown.stop()
        captureLimit.stop()
        revealCap.stop()
        settle.stop()
        failsafe.stop()
        covered = []
        Colors.snap = false
        phase = "idle"
        flushQueue()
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
        onExited: {
            root.launchApplier()
            root.finish()
        }
    }

    Process {
        id: applier
        onExited: {
            if (root.phase === "apply")
                settle.restart()
            root.flushQueue()
        }
    }

    // a screen that is off never delivers its picture
    Timer { id: captureLimit; interval: 220; onTriggered: root.apply() }
    // one frame so the compositor presents the captured cover before colours swap
    Timer { id: shown; interval: 16; onTriggered: root.apply() }
    // apps have been told once rice-apply exits; give Qt/GTK/Electron time to commit a frame
    Timer { id: settle; interval: 180; onTriggered: root.reveal() }
    // upper bound in case a hook in rice-apply stalls
    Timer { id: revealCap; interval: 450; onTriggered: root.reveal() }
    // whatever goes wrong, never leave a picture over the screen
    Timer { id: failsafe; interval: 4000; onTriggered: root.finish() }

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
