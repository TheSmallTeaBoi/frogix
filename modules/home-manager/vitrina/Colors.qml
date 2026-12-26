pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property string path: `${Quickshell.env("HOME")}/.cache/wal/colors.json`

    property color bg: "#10131a"
    property color fg: "#c6cad2"
    property color accent: "#7aa2f7"
    // recording, critical notifications, confirming a shutdown
    property color danger: "#f7768e"
    property color muted: "#565f89"

    property color card: "#1d2029"        // blocks inside a panel
    property color cardHover: "#262a35"
    property color selected: "#7aa2f7"    // where you are: active tile, current row or tab
    property color selectedText: "#10131a"
    property color border: "#363a47"
    property color accentText: "#10131a"  // on top of accent and danger
    property color dangerText: "#10131a"
    // no outlines: tone separates things. kept as a token so one line brings them back
    readonly property color hairline: "transparent"
    property color second: "#bbca7f"
    property color third: "#5db199"

    // frogix.look
    readonly property int panelRadius: Look.panelRadius
    readonly property int cardRadius: Look.cardRadius
    readonly property int controlRadius: Look.controlRadius
    readonly property int barHeight: Look.barHeight
    readonly property int frame: Look.frame // border around the main screen
    readonly property int frameRadius: Look.windowRadius + Look.gap // so the curves run parallel

    function alpha(c, a) {
        return Qt.alpha(c, parseInt(a, 16) / 255)
    }

    // a new wallpaper fades in; the first palette just applies
    property bool loaded: false
    // set by ThemeWave: the colours change unseen, so they must not fade
    property bool snap: false
    Behavior on bg { enabled: root.loaded && !root.snap; ColorAnimation { duration: Motion.palette } }
    Behavior on fg { enabled: root.loaded && !root.snap; ColorAnimation { duration: Motion.palette } }
    Behavior on accent { enabled: root.loaded && !root.snap; ColorAnimation { duration: Motion.palette } }
    Behavior on danger { enabled: root.loaded && !root.snap; ColorAnimation { duration: Motion.palette } }
    Behavior on muted { enabled: root.loaded && !root.snap; ColorAnimation { duration: Motion.palette } }
    Behavior on card { enabled: root.loaded && !root.snap; ColorAnimation { duration: Motion.palette } }
    Behavior on cardHover { enabled: root.loaded && !root.snap; ColorAnimation { duration: Motion.palette } }
    Behavior on selected { enabled: root.loaded && !root.snap; ColorAnimation { duration: Motion.palette } }
    Behavior on selectedText { enabled: root.loaded && !root.snap; ColorAnimation { duration: Motion.palette } }
    Behavior on second { enabled: root.loaded && !root.snap; ColorAnimation { duration: Motion.palette } }
    Behavior on third { enabled: root.loaded && !root.snap; ColorAnimation { duration: Motion.palette } }
    Behavior on border { enabled: root.loaded && !root.snap; ColorAnimation { duration: Motion.palette } }
    Behavior on accentText { enabled: root.loaded && !root.snap; ColorAnimation { duration: Motion.palette } }
    Behavior on dangerText { enabled: root.loaded && !root.snap; ColorAnimation { duration: Motion.palette } }

    FileView {
        path: root.path
        watchChanges: true
        blockLoading: true
        onFileChanged: this.reload()
        onLoaded: {
            try {
                const c = JSON.parse(this.text())
                if (!c || !c.special || !c.colors)
                    return
                root.bg = c.special.sunken ?? c.special.background // a step below windows, so panels stand out over them
                root.fg = c.special.foreground
                root.accent = c.special.accent ?? c.colors.color1
                root.danger = c.special.error ?? c.colors.color2
                root.muted = c.special.subtle ?? c.colors.color8
                root.card = c.special.raised ?? root.alpha(c.special.foreground, "0f")
                root.cardHover = c.special.overlay ?? root.alpha(c.special.foreground, "1a")
                root.selected = c.special.accent ?? c.colors.color1
                root.second = c.special.second ?? c.colors.color3
                root.third = c.special.third ?? c.colors.color6
                root.selectedText = c.special.on_accent ?? c.special.background
                root.accentText = c.special.on_accent ?? c.special.background
                root.dangerText = c.special.on_error ?? c.special.background
                root.border = c.special.border ?? c.colors.color8
                root.loaded = true
            } catch (e) {
                // ignore transient partial write during pywal regeneration
            }
        }
    }
}
