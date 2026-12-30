//@ pragma AppId frogix-settings
import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell.Widgets
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications
import Quickshell.Services.Polkit
import Quickshell.Services.SystemTray
import Quickshell.Wayland
import "."
import "Lyrics.js" as Lyrics

ShellRoot {
    id: shell

    readonly property string runtimeDir: Quickshell.env("XDG_RUNTIME_DIR") || "/run/user/1000"
    readonly property string niriSockInit: "NIRI_SOCKET=${NIRI_SOCKET:-$(ls \"${XDG_RUNTIME_DIR:-/run/user/$(id -u)}\"/niri*.sock 2>/dev/null | head -1)}"

    readonly property var mainScreen: Quickshell.screens.find(s => s.name === Quickshell.env("FROGIX_MAIN_SCREEN")) ?? Quickshell.primaryScreen
    readonly property var sideScreens: Quickshell.screens.filter(s => s !== shell.mainScreen)
    readonly property var mainWs: wsByOutput[Quickshell.env("FROGIX_MAIN_SCREEN")] ?? null

    property var wsByOutput: ({})
    property var niriWindows: []
    property var focusedWindowId: null
    property string focusedOutput: ""
    property bool windowsSynced: false

    Process {
        id: wsSeed
        command: ["sh", "-c", `${shell.niriSockInit} exec niri msg --json workspaces`]
        running: true
        stdout: StdioCollector {
            onStreamFinished: {
                let list = []
                try {
                    list = JSON.parse(this.text)
                } catch (e) {
                    return
                }
                if (!shell.focusedOutput)
                    applyWs(list)
            }
        }
    }

    Process {
        id: wsStream
        command: ["sh", "-c", `${shell.niriSockInit} exec niri msg --json event-stream`]
        running: true
        stdout: SplitParser {
            onRead: (data) => {
                let evt = null
                try {
                    evt = JSON.parse(data)
                } catch (e) {
                    return
                }
                if (evt.WorkspacesChanged) {
                    applyWs(evt.WorkspacesChanged.workspaces)
                } else if (evt.WorkspaceActivated) {
                    activateWs(evt.WorkspaceActivated.id, evt.WorkspaceActivated.focused)
                } else if (evt.WindowsChanged) {
                    shell.niriWindows = evt.WindowsChanged.windows
                    shell.focusedWindowId = shell.niriWindows.find(w => w.is_focused)?.id ?? null
                    shell.windowsSynced = true
                } else if (evt.WindowFocusChanged) {
                    shell.focusedWindowId = evt.WindowFocusChanged.id
                } else if (evt.WindowOpenedOrChanged) {
                    const w = evt.WindowOpenedOrChanged.window
                    shell.niriWindows = shell.niriWindows.filter(o => o.id !== w.id).concat([w])
                } else if (evt.WindowClosed) {
                    shell.niriWindows = shell.niriWindows.filter(o => o.id !== evt.WindowClosed.id)
                } else if (evt.WorkspaceUrgencyChanged) {
                    urgentWs(evt.WorkspaceUrgencyChanged.id, evt.WorkspaceUrgencyChanged.urgent)
                }
            }
        }
        onExited: (code) => {
            shell.focusedOutput = ""
            shell.windowsSynced = false
            wsRestart.restart()
        }
    }

    function applyWs(list) {
        const focused = list.find(w => w.is_focused)
        focusedOutput = focused ? focused.output || "" : ""
        const byOutput = {}
        for (let i = 0; i < list.length; i++) {
            const w = list[i]
            if (!byOutput[w.output])
                byOutput[w.output] = []
            byOutput[w.output].push({
                id: w.id,
                idx: w.idx,
                name: w.name,
                focused: w.is_focused,
                urgent: w.is_urgent,
                active: w.is_active
            })
        }
        const state = {}
        for (const out in byOutput) {
            const wss = byOutput[out].sort((a, b) => a.idx - b.idx)
            const active = wss.find(w => w.active) ?? null
            const prev = wsByOutput[out]
            let changedAt = prev ? prev.changedAt : Date.now()
            if (prev && active && prev.activeId !== active.id)
                changedAt = Date.now()
            state[out] = {
                list: wss,
                activeId: active ? active.id : 0,
                changedAt: changedAt
            }
        }
        wsByOutput = state
    }

    function activateWs(id, focused) {
        const state = {}
        for (const out in wsByOutput) {
            const st = wsByOutput[out]
            if (!st.list.some(w => w.id === id)) {
                state[out] = st
                continue
            }
            if (focused)
                focusedOutput = out
            const list = st.list.map(w => ({
                id: w.id,
                idx: w.idx,
                name: w.name,
                focused: w.id === id ? focused : false,
                urgent: w.id === id ? false : w.urgent, // looking at it settles it
                active: w.id === id
            }))
            state[out] = {
                list: list,
                activeId: id,
                changedAt: st.activeId !== id ? Date.now() : st.changedAt
            }
        }
        wsByOutput = state
    }

    function urgentWs(id, urgent) {
        const state = {}
        for (const out in wsByOutput) {
            const st = wsByOutput[out]
            state[out] = st.list.some(w => w.id === id)
                ? Object.assign({}, st, { list: st.list.map(w => w.id === id ? Object.assign({}, w, { urgent: urgent }) : w) })
                : st
        }
        wsByOutput = state
    }

    Timer {
        id: wsRestart
        interval: 1000
        onTriggered: {
            wsStream.running = false
            wsStream.running = true
        }
    }

    function focusWorkspace(idx) {
        Quickshell.execDetached(["sh", "-c", `${shell.niriSockInit} exec niri msg action focus-workspace "$1"`, "--", String(idx)])
    }

    function stepWorkspace(down) {
        Quickshell.execDetached(["sh", "-c", `${shell.niriSockInit} exec niri msg action ${down ? "focus-workspace-down" : "focus-workspace-up"}`])
    }

    NotificationServer {
        id: ns
        bodySupported: true
        actionsSupported: true
        keepOnReload: true

        onNotification: (n) => {
            n.tracked = true
            if (!shell.islandExpanded)
                shell.unreadIds = Object.assign({}, shell.unreadIds, { [n.id]: true })
            const nextTimes = Object.assign({}, shell.notifTimes)
            nextTimes[n.id] = Date.now()
            shell.notifTimes = nextTimes
            if (shell.dnd || shell.isAppMuted(n.appName))
                return
            if (!shell.islandExpanded) {
                shell.flashNotif = n
                shell.startNotifCountdown()
            }
        }
    }

    property var mutedApps: []

    FileView {
        id: mutedAppsFile
        path: `${Quickshell.env("HOME")}/.local/state/vitrina-muted-apps`
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            const lines = String(text()).split("\n").map(s => s.trim()).filter(s => s.length > 0)
            shell.mutedApps = lines
        }
        onLoadFailed: shell.mutedApps = []
    }

    function isAppMuted(appName) {
        const key = String(appName || "").trim().toLowerCase()
        if (key.length === 0)
            return false
        return mutedApps.some(a => a.toLowerCase() === key)
    }

    function toggleAppMute(appName) {
        const name = String(appName || "").trim()
        if (name.length === 0)
            return
        const key = name.toLowerCase()
        const next = isAppMuted(name) ? mutedApps.filter(a => a.toLowerCase() !== key) : mutedApps.concat([name])
        mutedApps = next
        mutedAppsFile.setText(next.join("\n") + (next.length > 0 ? "\n" : ""))
    }

    /* quickshell leaves expiry to the shell: honour the sender's timeout, and
       drop a transient one with its toast */
    Timer {
        interval: 500
        repeat: true
        running: ns.trackedNotifications.values.length > 0
        onTriggered: {
            const now = Date.now()
            // a copy: expiring changes the list
            for (const n of ns.trackedNotifications.values.slice()) {
                const limit = n.expireTimeout > 0 ? n.expireTimeout : (n.transient ? 8000 : 0)
                if (limit === 0 || now - (shell.notifTimes[n.id] ?? now) < limit)
                    continue
                if (n === shell.flashNotif) {
                    if (shell.notifHovering)
                        continue // being read
                    shell.flashNotif = null
                    shell.stopNotifCountdown()
                }
                n.expire()
            }
        }
    }

    property var flashNotif: null
    property var notifTimes: ({})
    property real notifProgress: 0
    property real nowTick: Date.now()
    property bool notifHovering: false

    Timer {
        id: ageTickTimer
        interval: 30000
        repeat: true
        running: true
        onTriggered: shell.nowTick = Date.now()
    }

    NumberAnimation {
        id: notifCountdownAnim
        target: shell
        property: "notifProgress"
        from: 1
        to: 0
        duration: 8000
        easing.type: Easing.Linear
        paused: shell.notifHovering
        onFinished: {
            if (shell.notifProgress <= 0.001 && !shell.notifHovering)
                shell.flashNotif = null
        }
    }

    function startNotifCountdown() {
        notifCountdownAnim.stop()
        shell.notifProgress = 1
        notifCountdownAnim.start()
    }

    function stopNotifCountdown() {
        notifCountdownAnim.stop()
        shell.notifProgress = 0
    }

    function fmtAge(id, nowMs) {
        const ts = notifTimes[id]
        if (!ts)
            return ""
        const sec = Math.max(0, Math.floor((nowMs - ts) / 1000))
        if (sec < 60)
            return "now"
        const min = Math.floor(sec / 60)
        if (min < 60)
            return min + "m"
        const hr = Math.floor(min / 60)
        if (hr < 24)
            return hr + "h"
        return Math.floor(hr / 24) + "d"
    }

    function resolveNotifIcon(n) {
        if (!n)
            return ""
        const raw = String(n.appIcon || "").trim()
        if (raw.length > 0) {
            if (raw.startsWith("file://"))
                return raw
            if (raw.startsWith("/"))
                return "file://" + raw
            const resolved = resolveAppIcon(raw)
            if (resolved && resolved.length > 0)
                return resolved
        }
        const entry = String(n.desktopEntry || "").trim()
        if (entry.length > 0) {
            const byEntry = resolveAppIcon(entry)
            if (byEntry && byEntry.length > 0)
                return byEntry
        }
        return ""
    }

    /* mirrors island.expanded; the notification server lives outside the
       panel component, so it can't reach the island's id directly */
    property bool islandExpanded: false
    property bool dnd: false

    onDndChanged: {
        if (dnd) {
            flashNotif = null
            notifHovering = false
            stopNotifCountdown()
        }
        if (shell.osdArmed)
            shell.showToggleOsd("\uf1f6", dnd ? "Do Not Disturb On" : "Do Not Disturb Off", dnd)
    }

    /* do not disturb is a shell setting, so persist it outside the nix store */
    FileView {
        id: dndState
        path: `${Quickshell.env("HOME")}/.local/state/vitrina-dnd`
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: shell.dnd = String(text()).trim() === "on"
        onLoadFailed: shell.dnd = false
    }

    function setDnd(on) {
        if (dnd === on)
            return
        dnd = on
        dndState.setText(on ? "on\n" : "off\n")
    }

    /* off | on (warm right now, at any hour) | auto (warm after sunset) */
    property string nightMode: "off"
    property int nightTemp: 4000
    readonly property bool nightLight: nightMode !== "off"
    onNightModeChanged: {
        if (shell.osdArmed)
            shell.showToggleOsd("\uf186", nightMode === "auto" ? "Night Light Auto" : (nightLight ? "Night Light On" : "Night Light Off"), nightLight)
    }

    /* caffeine (idle inhibit) switch state, mirrored by the vitrina-caffeine
       script */
    property bool caffeine: false
    onCaffeineChanged: {
        if (shell.osdArmed)
            shell.showToggleOsd("\uf0f4", caffeine ? "Caffeine On" : "Caffeine Off", caffeine)
    }

    FileView {
        path: `${shell.runtimeDir}/vitrina-caffeine`
        watchChanges: true
        printErrors: false
        onFileChanged: {
            reload()
            shell.caffeine = loaded
        }
        onLoaded: shell.caffeine = true
        onLoadFailed: shell.caffeine = false
    }

    Process {
        id: caffeineToggle
        command: ["vitrina-caffeine"]
    }

    /* night light "<mode> <kelvin>", written by the vitrina-nightlight script */
    FileView {
        path: `${Quickshell.env("HOME")}/.config/rice/nightlight`
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            const parts = String(text()).trim().split(/\s+/)
            /* the script truncates before writing; skip a half-written read */
            if (parts.length < 2)
                return
            shell.nightMode = parts[0] === "on" || parts[0] === "auto" ? parts[0] : "off"
            const t = parseInt(parts[1], 10)
            if (!isNaN(t) && !nightTempTimer.running)
                shell.nightTemp = t
        }
        onLoadFailed: shell.nightMode = "off"
    }

    function setNightMode(mode) {
        if (isLocked("daylight.nightLight"))
            return tellLocked("frogix.daylight.nightLight")
        Quickshell.execDetached(["vitrina-nightlight", mode])
    }

    /* each change restarts wlsunset, so wait for the slider to settle */
    Timer {
        id: nightTempTimer
        interval: 250
        onTriggered: Quickshell.execDetached(["vitrina-nightlight", "temp", String(shell.nightTemp)])
    }

    function setNightTemp(kelvin) {
        shell.nightTemp = Math.max(2500, Math.min(6000, Math.round(kelvin / 100) * 100))
        nightTempTimer.restart()
    }

    Process {
        id: nightLightToggle
        command: ["vitrina-nightlight"]
    }

    /* ---------------------------------------------------------------- calendar */
    function toggleCalendar() {
        if (!islandWindow)
            return
        if (islandWindow.expanded && islandWindow.tab === "calendar") {
            islandWindow.toggleExpand()
            return
        }
        closeLauncher()
        islandWindow.tab = "calendar"
        if (!islandWindow.expanded)
            islandWindow.toggleExpand()
    }

    /* ---------------------------------------------------------------- timer / pomodoro */
    property int timerRemaining: 0
    property int timerTotal: 0
    property bool timerRunning: false
    property string timerLabel: ""

    Timer {
        id: countdownTimer
        interval: 1000
        repeat: true
        running: shell.timerRunning && shell.timerRemaining > 0
        onTriggered: {
            if (shell.timerRemaining > 1) {
                shell.timerRemaining -= 1
            } else {
                const doneLabel = shell.timerLabel.length > 0 ? shell.timerLabel : "Timer"
                shell.timerRemaining = 0
                shell.timerTotal = 0
                shell.timerRunning = false
                shell.timerLabel = ""
                Quickshell.execDetached(["notify-send", "-u", "critical", "-a", "Timer", doneLabel + " finished", "Countdown reached 0:00"])
            }
        }
    }

    function startTimer(seconds, label) {
        const s = Math.max(1, Math.floor(seconds))
        shell.timerTotal = s
        shell.timerRemaining = s
        shell.timerLabel = label || "Timer"
        shell.timerRunning = true
    }

    function toggleTimerPause() {
        if (shell.timerRemaining <= 0)
            return
        shell.timerRunning = !shell.timerRunning
    }

    function cancelTimer() {
        shell.timerRunning = false
        shell.timerRemaining = 0
        shell.timerTotal = 0
        shell.timerLabel = ""
    }

    function parseTimerDuration(raw) {
        const s = String(raw || "").trim().toLowerCase()
        if (s.length === 0)
            return 0
        if (/^\d+$/.test(s))
            return parseInt(s, 10) * 60
        let total = 0
        let matched = false
        const re = /(\d+)\s*([hms])/g
        let m
        while ((m = re.exec(s)) !== null) {
            matched = true
            const n = parseInt(m[1], 10)
            if (m[2] === "h")
                total += n * 3600
            else if (m[2] === "m")
                total += n * 60
            else
                total += n
        }
        return matched ? total : 0
    }

    /* ---------------------------------------------------------------- display brightness */
    property bool brightAvailable: false
    property real brightVal: 0.5

    Process {
        id: brightStatusProc
        command: ["vitrina-bright", "status"]
        running: true
        stdout: SplitParser {
            onRead: (line) => {
                const parts = line.trim().split(/\s+/)
                if (parts[0] === "available") {
                    shell.brightAvailable = true
                    const v = parseInt(parts[1], 10)
                    if (!isNaN(v))
                        shell.brightVal = Math.max(0, Math.min(1, v / 100))
                } else {
                    shell.brightAvailable = false
                }
            }
        }
    }

    Timer {
        id: brightSetTimer
        interval: 120
        property int pct: 50
        onTriggered: Quickshell.execDetached(["vitrina-bright", "set", String(pct)])
    }

    function setBrightness(v) {
        if (!shell.brightAvailable)
            return
        const clamped = Math.max(0, Math.min(1, v))
        shell.brightVal = clamped
        brightSetTimer.pct = Math.round(clamped * 100)
        brightSetTimer.restart()
    }

    /* ---------------------------------------------------------------- appearance & wallpapers */
    property string riceMode: "dark"
    /* the user's choice: light, dark or auto ("" until one is made) */
    property string ricePreference: ""
    readonly property string riceChoice: ricePreference === "" ? riceMode : ricePreference
    property bool walCycleEnabled: true
    property int walCycleMins: 15
    property var wallpapers: []

    FileView {
        id: riceModeView
        path: `${Quickshell.env("HOME")}/.config/rice/mode`
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            const m = String(text()).trim()
            shell.riceMode = m === "light" ? "light" : "dark"
        }
        onLoadFailed: shell.riceMode = "dark"
    }

    FileView {
        path: `${Quickshell.env("HOME")}/.config/rice/preference`
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            const p = String(text()).trim()
            if (p === "light" || p === "dark" || p === "auto")
                shell.ricePreference = p
        }
        onLoadFailed: shell.ricePreference = ""
    }

    Process {
        id: walCycleStatusProc
        command: ["vitrina-walcycle", "status"]
        running: true
        stdout: SplitParser {
            onRead: (line) => {
                const parts = line.trim().split(/\s+/)
                if (parts.length >= 2) {
                    shell.walCycleEnabled = parts[0] === "1"
                    const m = parseInt(parts[1], 10)
                    if (!isNaN(m))
                        shell.walCycleMins = m
                }
            }
        }
    }

    Process {
        id: wallpapersProc
        command: ["vitrina-wallpapers"]
        stdout: StdioCollector {
            onStreamFinished: {
                shell.wallpapers = this.text.split("\n").map(s => s.trim()).filter(s => s.length > 0)
            }
        }
    }

    function setWalCycle(mins) {
        if (isLocked("pywal.cycleInterval"))
            return tellLocked("frogix.pywal.cycleInterval")
        shell.walCycleEnabled = mins > 0
        shell.walCycleMins = mins
        Quickshell.execDetached(["vitrina-walcycle", "set", String(mins)])
    }

    function setRiceMode(mode) {
        if (shell.riceChoice === mode)
            return
        if (isLocked("pywal.mode"))
            return tellLocked("frogix.pywal.mode")
        shell.ricePreference = mode
        if (mode !== "auto")
            shell.riceMode = mode
        Quickshell.execDetached(["rice-mode", mode])
    }

    PolkitAgent {
        id: polkit
    }

    AskPassword {
        agent: polkit
        screen: shell.mainScreen
    }

    AppChooser {
        id: appChooser
        screen: shell.mainScreen
    }

    AskPermission {
        id: permission
        screen: shell.mainScreen
    }

    AskAgent {
        id: agentPrompt
        screen: shell.mainScreen
    }

    /* ---------------------------------------------------------------- settings window */
    property bool settingsOpen: false
    property string settingsPage: "appearance"
    readonly property string wallpapersDir: Quickshell.env("FROGIX_WALLPAPERS_DIR") || "~/Pictures/Wallpapers"
    readonly property var notifApps: ns.trackedNotifications.values.map(n => n.appName)

    Loader {
        active: shell.settingsOpen && shell.prefs.values !== undefined
        sourceComponent: SettingsWindow { host: shell }
    }

    function openSettings(page) {
        if (page.length > 0)
            settingsPage = page
        if (islandWindow)
            islandWindow.closeOverlays()
        if (settingsOpen)
            findSettings.running = true
        settingsOpen = true
    }

    /* already open, maybe on another workspace: go there */
    Process {
        id: findSettings
        command: ["sh", "-c", `${shell.niriSockInit} exec niri msg --json windows`]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const w = JSON.parse(this.text).find(w => w.title === "Settings" && w.app_id === "frogix-settings")
                    if (w)
                        Quickshell.execDetached(["sh", "-c", `${shell.niriSockInit} exec niri msg action focus-window --id ${w.id}`])
                } catch (e) {
                    // it is open somewhere, that will do
                }
            }
        }
    }

    function refreshNetwork() {
        wifiNetsProc.running = true
        connStatusProc.running = true
    }

    function refreshDisplays() {
        displaysProc.running = true
    }

    /* ---------------------------------------------------------------- choices
       kept by the frogix-settings program, which also knows what the
       configuration has decided */
    property var prefs: ({})
    property var pendingPrefs: ({})
    readonly property bool floatingBar: pref("look.floatingBar") === true
    Binding { target: Bar; property: "floating"; value: shell.floatingBar }
    readonly property int barInset: floatingBar ? Look.gap : 0
    readonly property int barExtent: Colors.barHeight + barInset
    // Niri adds the window gap after the exclusive zone. Its focus ring
    // extends into that gap, so reserve its width below the floating pills.
    readonly property int barReservation: barExtent + (floatingBar ? Look.focusRingWidth : 0)
    readonly property bool hasTouchpad: prefs.touchpad === true
    readonly property bool hasUpdates: prefs.updates === true
    readonly property bool hasRemapper: prefs.remapper === true
    property var settingsWindow: null

    function pref(key) {
        return shell.prefs.values?.[key]?.value
    }

    function isLocked(key) {
        return shell.prefs.values?.[key]?.locked === true
    }

    function tellLocked(option) {
        Quickshell.execDetached(["notify-send", "-a", "Settings", "Set in your configuration", option])
    }

    function setPref(key, value) {
        if (isLocked(key) || pref(key) === value)
            return
        const values = Object.assign({}, shell.prefs.values)
        values[key] = { value: value, locked: false }
        shell.prefs = Object.assign({}, shell.prefs, { values: values })
        shell.pendingPrefs[key] = JSON.stringify(value)
        prefTimer.restart()
    }

    // sliders send a lot of these
    Timer {
        id: prefTimer
        interval: 250
        onTriggered: {
            const command = ["frogix-settings", "set"]
            for (const key in shell.pendingPrefs)
                command.push(key, shell.pendingPrefs[key])
            shell.pendingPrefs = {}
            Quickshell.execDetached(command)
        }
    }

    Process {
        id: prefsProc
        command: ["frogix-settings", "dump"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    shell.prefs = JSON.parse(this.text)
                } catch (e) {
                    console.warn("frogix-settings dump failed")
                }
            }
        }
    }

    Binding {
        target: Motion
        property: "calm"
        value: shell.pref("look.reduceMotion") === true
    }

    Binding {
        target: Motion
        property: "lively"
        value: shell.pref("look.idleMotion") !== false
    }

    property var lists: ({ opens: {}, startup: [], apps: [], layouts: [] })

    function refreshLists() {
        listsProc.running = true
    }

    Process {
        id: listsProc
        command: ["frogix-settings", "lists"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    shell.lists = JSON.parse(this.text)
                } catch (e) {
                    // keep what was there
                }
            }
        }
    }

    function setStartup(action, id) {
        startupProc.command = ["frogix-settings", "startup", action, id]
        startupProc.running = true
    }

    Process {
        id: startupProc
        onExited: shell.refreshLists()
    }

    /* remapped keys, see Remap.qml. One command at a time and in order: the
       remaps of a device are paused while a key is recorded */
    property var remaps: []
    property string remapError: ""
    property var remapQueue: []

    function remap(args) {
        if (!shell.hasRemapper)
            return
        shell.remapQueue = shell.remapQueue.concat([args])
        nextRemap()
    }

    function nextRemap() {
        if (remapProc.running || shell.remapQueue.length === 0)
            return
        const args = shell.remapQueue[0]
        shell.remapQueue = shell.remapQueue.slice(1)
        remapProc.command = ["frogix-settings", "remap"].concat(args.length > 0 ? args : ["list"])
        remapProc.running = true
    }

    Process {
        id: remapProc
        stdout: StdioCollector { id: remapOut }
        stderr: StdioCollector { id: remapErr }
        onExited: (code) => {
            const what = remapProc.command[2]
            if (what === "list") {
                try {
                    const now = JSON.parse(remapOut.text)
                    // the order stays while the page is open
                    const place = d => { const at = shell.remaps.findIndex(o => o.device === d.device); return at < 0 ? 99 : at }
                    shell.remaps = now.sort((a, b) => place(a) - place(b))
                } catch (e) {
                    // keep what was there
                }
            } else {
                shell.remapError = code === 0 ? "" : remapErr.text.trim()
                if (what !== "pause" && shell.remapQueue.length === 0)
                    shell.remapQueue = [[]]
                // a key that was refused leaves the device paused
                if (what === "add" && code !== 0)
                    shell.remapQueue = [["resume", remapProc.command[3]]].concat(shell.remapQueue)
            }
            Qt.callLater(shell.nextRemap)
        }
    }

    function toggleCaffeine() {
        caffeineToggle.running = true
    }

    /* screens: a change is tried first, and only written down after a yes */
    property var screenTrial: null

    function screenKey(d) {
        return d.name + "|" + d.description
    }

    function screenLocked(d, what) {
        const all = shell.prefs.screens?.declared ?? {}
        const mine = all[d.name.toLowerCase()] ?? all[d.description.toLowerCase()] ?? []
        return mine.includes(what)
    }

    function tryScreen(d, change) {
        const key = screenKey(d)
        const back = shell.screenTrial && shell.screenTrial.key === key ? shell.screenTrial.back : ({ mode: d.mode, scale: d.scaleNumber, transform: d.turned, x: d.at.x, y: d.at.y })
        if (shell.screenTrial && shell.screenTrial.key !== key)
            revertScreen()
        const so_far = shell.screenTrial?.key === key ? shell.screenTrial.change : {}
        shell.screenTrial = { key: key, name: d.name, change: Object.assign({}, so_far, change), back: back, left: 15 }
        showScreen(d.name, change)
    }

    function showScreen(name, change) {
        const steps = []
        const to = `niri msg output "$1" `
        if (change.mode !== undefined)
            steps.push(to + `mode ${change.mode}`)
        if (change.scale !== undefined)
            steps.push(to + `scale ${change.scale}`)
        if (change.transform !== undefined)
            steps.push(to + `transform ${change.transform}`)
        if (change.x !== undefined)
            steps.push(to + `position set -- ${Math.round(change.x)} ${Math.round(change.y)}`)
        screenProc.command = ["sh", "-c", `${shell.niriSockInit} ${steps.join("; ")}`, "sh", name]
        screenProc.running = true
    }

    function keepScreen() {
        const t = shell.screenTrial
        if (!t)
            return
        shell.screenTrial = null
        const screens = Object.assign({}, shell.prefs.screens)
        const saved = Object.assign({}, screens.saved)
        saved[t.key] = Object.assign({}, saved[t.key], t.change)
        screens.saved = saved
        shell.prefs = Object.assign({}, shell.prefs, { screens: screens })
        Quickshell.execDetached(["frogix-settings", "screen", t.key, JSON.stringify(saved[t.key])])
    }

    function revertScreen() {
        const t = shell.screenTrial
        if (!t)
            return
        shell.screenTrial = null
        const back = {}
        for (const what in t.change)
            back[what] = t.back[what]
        showScreen(t.name, back)
    }

    Process {
        id: screenProc
        onExited: screenSettled.restart()
    }

    Timer {
        id: screenSettled
        interval: 400
        onTriggered: shell.refreshDisplays()
    }

    Timer {
        interval: 1000
        repeat: true
        running: shell.screenTrial !== null
        onTriggered: {
            if (shell.screenTrial.left <= 1)
                shell.revertScreen()
            else
                shell.screenTrial = Object.assign({}, shell.screenTrial, { left: shell.screenTrial.left - 1 })
        }
    }

    /* updates, done by the frogix-upgrade program */
    property var updates: ({})
    property var updateJob: ({})
    property bool updateAsked: false      // started from here, so show how it went
    readonly property bool checkingUpdates: updateCheckProc.running
    readonly property string stateDir: Quickshell.env("XDG_STATE_HOME") || `${Quickshell.env("HOME")}/.local/state`

    function takeUpdates(text) {
        try {
            shell.updates = JSON.parse(text)
        } catch (e) {
            // keep what was there
        }
    }

    function refreshUpdates(look) {
        if (!shell.hasUpdates)
            return
        updateStatusProc.running = true
        updateFile.reload()
        if (look) {
            shell.updateAsked = false
            updateCheckProc.running = true
        }
    }

    function startUpdate(what) {
        shell.updateAsked = true
        shell.updateJob = { running: true, step: "Starting", part: -1 }
        updateStartProc.command = ["frogix-upgrade", "start"].concat(what)
        updateStartProc.running = true
    }

    function restartComputer() {
        shell.launchDetached(["systemctl", "reboot"])
    }

    Process {
        id: updateStartProc
    }

    Process {
        id: updateStatusProc
        command: ["frogix-upgrade", "status"]
        stdout: StdioCollector { onStreamFinished: shell.takeUpdates(this.text) }
    }

    Process {
        id: updateCheckProc
        command: ["frogix-upgrade", "check"]
        stdout: StdioCollector { onStreamFinished: shell.takeUpdates(this.text) }
    }

    FileView {
        id: updateFile
        path: `${shell.stateDir}/frogix/upgrade.json`
        printErrors: false
        onLoaded: {
            let job = null
            try {
                job = JSON.parse(text())
            } catch (e) {
                return
            }
            // what the file says about the time before this start
            if (updateStartProc.running)
                return
            const ended = shell.updateJob.running && !job.running
            shell.updateJob = job
            if (ended)
                shell.refreshUpdates(false)
        }
    }

    Timer {
        interval: 400
        repeat: true
        running: shell.updateJob.running === true
        onTriggered: updateFile.reload()
    }

    /* wallpaper colour cache, done by wal-precache */
    property var precacheStatus: ({})
    property var precacheJob: ({})
    property bool precacheAsked: false

    function takePrecacheStatus(text) {
        try {
            shell.precacheStatus = JSON.parse(text)
        } catch (e) {
            // keep what was there
        }
    }

    function refreshPrecache() {
        precacheStatusProc.running = true
        precacheFile.reload()
    }

    function startPrecache() {
        shell.precacheAsked = true
        shell.precacheJob = { running: true, step: "Starting", part: -1 }
        precacheStartProc.command = ["wal-precache", "start"]
        precacheStartProc.running = true
    }

    function stopPrecache() {
        precacheStopProc.running = true
    }

    Process {
        id: precacheStartProc
    }

    Process {
        id: precacheStopProc
        command: ["wal-precache", "stop"]
        onExited: shell.refreshPrecache()
    }

    Process {
        id: precacheStatusProc
        command: ["wal-precache", "status"]
        stdout: StdioCollector { onStreamFinished: shell.takePrecacheStatus(this.text) }
    }

    FileView {
        id: precacheFile
        path: `${shell.stateDir}/frogix/wal-precache.json`
        printErrors: false
        onLoaded: {
            let job = null
            try {
                job = JSON.parse(text())
            } catch (e) {
                return
            }
            if (precacheStartProc.running)
                return
            const ended = shell.precacheJob.running && !job.running
            shell.precacheJob = job
            if (ended)
                shell.refreshPrecache()
        }
    }

    Timer {
        interval: 400
        repeat: true
        running: shell.precacheJob.running === true
        onTriggered: precacheFile.reload()
    }

    function refreshWallpapers() {
        wallpapersProc.running = true
        shell.refreshPrecache()
    }

    function openTaskManager() {
        shell.launchDetached(["kitty", "-e", "sh", "-c", "command -v btm >/dev/null 2>&1 && exec btm || exec top"])
    }

    /* what this computer is, and whether it needs attention */
    property var about: ({})

    Health {
        id: health
        about: shell.about
        cpu: shell.sysCpu
        ram: shell.sysRam
        temp: shell.sysTemp
    }

    Process {
        id: aboutProc
        command: ["vitrina-about"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    shell.about = JSON.parse(this.text)
                } catch (e) {
                    // keep what was there
                }
            }
        }
    }

    Timer {
        interval: 60000
        repeat: true
        running: shell.islandExpanded || shell.settingsOpen
        triggeredOnStart: true
        onTriggered: {
            aboutProc.running = true
            if (!shell.checkingUpdates)
                shell.refreshUpdates(false)
        }
    }

    /* like waveFrom, for the settings window; ThemeWave asks niri where it is */
    function waveFromSettings(item, mouse) {
        const p = item.mapToItem(null, mouse.x, mouse.y)
        themeWave.startFromWindow("Settings", p.x, p.y)
    }

    ThemeWave {
        id: themeWave
        mainScreen: shell.mainScreen
        workspaces: shell.wsByOutput
        onBusyChanged: if (!busy) shell.pendingWallpaper = ""
    }

    property string currentWallpaper: ""
    /* clicked, but its colours are still being worked out */
    property string pendingWallpaper: ""

    FileView {
        path: `${Quickshell.env("HOME")}/.config/rice/wallpaper`
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: shell.currentWallpaper = String(text()).trim()
    }

    /* the next theme change spreads from this point of an island item */
    function waveFrom(item, mouse) {
        const p = item.mapToItem(null, mouse.x, mouse.y)
        const s = shell.mainScreen
        themeWave.startFrom((s ? s.x : 0) + p.x, (s ? s.y : 0) + p.y)
    }

    /* the same choice the timer makes, see wallpaper/pick.py */
    function shuffleWallpaper() {
        pickProc.running = true
    }

    Process {
        id: pickProc
        command: ["wal-pick"]
        stdout: StdioCollector {
            onStreamFinished: shell.applyWallpaper(String(this.text).trim())
        }
    }

    property var favouriteWalls: []
    property var hiddenWalls: []
    property string wallFilter: "all"     // all, favourites, hidden
    /* only depends on the marks its filter is about, so marking a favourite
       does not rebuild the whole grid */
    readonly property var shownWallpapers: wallFilter === "favourites" ? wallpapers.filter(w => favouriteWalls.includes(w))
        : (hiddenWalls.length === 0 && wallFilter === "all" ? wallpapers
        : wallpapers.filter(w => hiddenWalls.includes(w) === (wallFilter === "hidden")))

    function markWallpaper(kind, path) {
        const flip = (list) => list.includes(path) ? list.filter(w => w !== path) : list.concat([path])
        if (kind === "favourite")
            shell.favouriteWalls = flip(shell.favouriteWalls)
        else
            shell.hiddenWalls = flip(shell.hiddenWalls)
        Quickshell.execDetached(["wal-pick", kind, path])
    }

    FileView {
        path: `${Quickshell.env("HOME")}/.config/rice/favourites`
        printErrors: false
        onLoaded: shell.favouriteWalls = String(text()).split("\n").filter(s => s.length > 0)
    }

    FileView {
        path: `${Quickshell.env("HOME")}/.config/rice/hidden`
        printErrors: false
        onLoaded: shell.hiddenWalls = String(text()).split("\n").filter(s => s.length > 0)
    }

    function applyWallpaper(path) {
        if (!path || path.length === 0)
            return
        shell.pendingWallpaper = path
        Quickshell.execDetached(["set-wal", path])
    }

    /* ---------------------------------------------------------------- scratchpad */
    property string scratchNote: ""

    FileView {
        id: scratchFile
        path: `${Quickshell.env("HOME")}/.local/state/vitrina-note`
        watchChanges: true
        printErrors: false
        onLoaded: {
            const txt = String(text())
            if (txt !== shell.scratchNote)
                shell.scratchNote = txt
        }
        onLoadFailed: shell.scratchNote = ""
    }

    Timer {
        id: scratchSaveTimer
        interval: 450
        onTriggered: scratchFile.setText(shell.scratchNote)
    }

    function updateScratchNote(txt) {
        if (shell.scratchNote === txt)
            return
        shell.scratchNote = txt
        scratchSaveTimer.restart()
    }

    /* ---------------------------------------------------------------- displays */
    property var displaysList: []

    Process {
        id: displaysProc
        command: ["sh", "-c", `${shell.niriSockInit} exec niri msg --json outputs`]
        stdout: StdioCollector {
            onStreamFinished: {
                let raw = null
                try {
                    raw = JSON.parse(this.text)
                } catch (e) {
                    return
                }
                const out = []
                for (const key in raw) {
                    const o = raw[key]
                    if (!o)
                        continue
                    const mode = (o.modes && o.current_mode !== undefined && o.modes[o.current_mode]) ? o.modes[o.current_mode] : null
                    const hz = mode ? Math.round(mode.refresh_rate / 1000) : 0
                    const res = mode ? (mode.width + "\u00d7" + mode.height + (hz > 0 ? " @ " + hz + "Hz" : "")) : ""
                    const scale = o.logical ? Number(o.logical.scale).toFixed(1) + "\u00d7" : ""
                    const transform = o.logical && o.logical.transform && o.logical.transform !== "Normal" ? o.logical.transform : ""
                    const turns = { Normal: "normal", "90": "90", "180": "180", "270": "270" }
                    const id = (m) => `${m.width}x${m.height}@${(m.refresh_rate / 1000).toFixed(3)}`
                    const seen = {}
                    out.push({
                        description: [o.make, o.model, o.serial || "Unknown"].join(" "),
                        mode: mode ? id(mode) : "",
                        modes: (o.modes || []).filter(m => m.refresh_rate > 23000 && !seen[id(m)] && (seen[id(m)] = true)).sort((a, b) => b.width * b.height - a.width * a.height || b.refresh_rate - a.refresh_rate).map(m => ({
                                key: id(m), label: `${m.width} \u00d7 ${m.height}, ${(m.refresh_rate / 1000).toFixed(m.refresh_rate % 1000 === 0 ? 0 : 2)} Hz`
                            })),
                        scaleNumber: o.logical ? o.logical.scale : 0,
                        turned: o.logical ? (turns[o.logical.transform] ?? "") : "",
                        at: o.logical ? { x: o.logical.x, y: o.logical.y, width: o.logical.width, height: o.logical.height } : null,
                        name: o.name || key,
                        model: [o.make || "", o.model || ""].join(" ").trim(),
                        res: res,
                        scale: scale,
                        transform: transform,
                        isMain: (o.name || key) === Quickshell.env("FROGIX_MAIN_SCREEN")
                    })
                }
                out.sort((a, b) => (b.isMain ? 1 : 0) - (a.isMain ? 1 : 0) || a.name.localeCompare(b.name))
                shell.displaysList = out
            }
        }
    }

    /* ---------------------------------------------------------------- system stats */
    property int sysCpu: 0
    property int sysRam: 0
    property string sysTemp: "-"

    Process {
        id: sysStatsProc
        command: ["vitrina-sysstats"]
        stdout: SplitParser {
            onRead: (line) => {
                const parts = line.trim().split(/\s+/)
                if (parts.length >= 3) {
                    shell.sysCpu = parseInt(parts[0], 10) || 0
                    shell.sysRam = parseInt(parts[1], 10) || 0
                    shell.sysTemp = parts[2]
                }
            }
        }
    }

    Timer {
        id: sysStatsTimer
        interval: 3000
        repeat: true
        running: shell.islandExpanded || (shell.settingsOpen && shell.settingsPage === "computer")
        triggeredOnStart: true
        onTriggered: {
            if (!sysStatsProc.running)
                sysStatsProc.running = true
        }
    }

    /* ---------------------------------------------------------------- screen capture */
    Timer {
        id: captureDelayTimer
        interval: 260
        property string kind: ""
        onTriggered: {
            if (kind === "region")
                Quickshell.execDetached(["sh", "-c", `${shell.niriSockInit} exec niri msg action screenshot`])
            else if (kind === "screen")
                Quickshell.execDetached(["sh", "-c", `${shell.niriSockInit} exec niri msg action screenshot-screen`])
            else if (kind === "window")
                Quickshell.execDetached(["sh", "-c", `${shell.niriSockInit} exec niri msg action screenshot-window`])
            else if (kind === "color")
                Quickshell.execDetached(["vitrina-colorpick"])
        }
    }

    function captureScreen(kind) {
        if (islandWindow)
            islandWindow.closeOverlays()
        closeLauncher()
        captureDelayTimer.kind = kind
        captureDelayTimer.restart()
    }

    /* ---------------------------------------------------------------- privacy indicators */
    property bool micInUse: false
    property bool camInUse: false

    Process {
        id: deviceStatusProc
        command: ["vitrina-devices"]

        stdout: SplitParser {
            onRead: (line) => {
                const parts = line.trim().split(/\s+/)
                if (parts.length >= 2) {
                    shell.micInUse = parts[0] === "1"
                    shell.camInUse = parts[1] === "1"
                }
            }
        }
    }

    Timer {
        id: deviceStatusTimer
        interval: 2000
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: {
            if (!deviceStatusProc.running)
                deviceStatusProc.running = true
        }
    }

    /* ---------------------------------------------------------------- recording */
    property bool recording: false
    property int recordSecs: 0
    property string recordFile: ""
    property bool recordMic: false

    Process {
        id: recordStatusProc
        command: ["vitrina-record", "status"]

        stdout: SplitParser {
            onRead: (line) => {
                const parts = line.trim().split(" ")
                if (parts[0] === "recording") {
                    shell.recording = true
                    shell.recordSecs = parseInt(parts[1], 10) || 0
                    shell.recordFile = parts.slice(2).join(" ")
                } else if (parts[0] === "idle") {
                    shell.recording = false
                    shell.recordSecs = 0
                    shell.recordFile = ""
                }
            }
        }
    }

    FileView {
        id: recordStateFlag
        path: `${shell.runtimeDir}/vitrina-record`
        watchChanges: true
        printErrors: false
        onFileChanged: {
            reload()
            recordStatusProc.running = true
        }
        onLoaded: recordStatusProc.running = true
        onLoadFailed: {
            shell.recording = false
            shell.recordSecs = 0
            shell.recordFile = ""
        }
    }

    Timer {
        id: recordPoll
        interval: 1000
        running: shell.recording
        repeat: true
        onTriggered: recordStatusProc.running = true
    }

    Process {
        id: recordCmd
        onExited: {
            recordStatusProc.running = false
            recordStatusProc.running = true
        }
    }

    function record(action) {
        const args = ["vitrina-record", action]
        if (action === "start" && shell.recordMic)
            args.push("--mic")
        recordCmd.command = args
        recordCmd.running = true
    }

    function fmtDuration(sec) {
        const s = Math.max(0, Math.floor(sec || 0))
        const h = Math.floor(s / 3600)
        const m = Math.floor((s % 3600) / 60)
        const r = s % 60
        const mm = (m < 10 && h > 0 ? "0" : "") + m
        const ss = (r < 10 ? "0" : "") + r
        return h > 0 ? h + ":" + mm + ":" + ss : m + ":" + ss
    }

    /* ---------------------------------------------------------------- launcher */
    property var islandWindow: null
    property bool launcherOpen: false
    property bool launcherClosing: false
    property var launcherScreen: null
    property string launcherMode: "apps"
    property string launcherQuery: ""
    property int launcherIndex: 0
    property var launcherItems: []
    property string launcherHint: ""
    property var windowData: []
    property string notifTarget: ""
    property var emojiData: null
    property var fileResults: []

    property var clipboardHist: []

    readonly property var launcherModes: [
        { "id": "apps", "label": "All", "icon": "", "placeholder": "Search" },
        { "id": "windows", "label": "Windows", "icon": "", "placeholder": "Search" },
        { "id": "calc", "label": "Calc", "icon": "󰪚", "placeholder": "Enter an expression…" },
        { "id": "emoji", "label": "Emoji", "icon": "󰞅", "placeholder": "Search" },
        { "id": "clipboard", "label": "Clipboard", "icon": "󰱿", "placeholder": "Search clipboard" }
    ]
    readonly property var launcherModeInfo: {
        const found = launcherModes.find(m => m.id === launcherMode)
        return found ? found : launcherModes[0]
    }

    // Keybindings send one line over a local socket to avoid starting Qt
    // for each keypress. Keep the regular IPC entry points for other callers.
    SocketServer {
        path: shell.runtimeDir + "/vitrina-launcher.sock"
        active: true
        handler: Socket {
            id: keySocket
            parser: SplitParser {
                onRead: mode => {
                    keySocket.connected = false
                    if (shell.launcherModes.some(m => m.id === mode))
                        shell.openLauncher(mode)
                }
            }
        }
    }

    IpcHandler {
        target: "vitrina"

        function launcher(mode: string): void {
            shell.openLauncher(mode)
        }

        function close(): void {
            shell.closeLauncher()
        }

        /* page: network, bluetooth, appearance, displays, sound,
           input, notifications, apps, power, shortcuts, computer, updates, or
           empty for the last one */
        function settings(page: string): void {
            shell.openSettings(page)
        }

        function calendar(): void {
            shell.toggleCalendar()
        }

        /* the portal asking what to open something with */
        function choose(request: string): string {
            appChooser.choose(request)
            return "ok"
        }

        function unchoose(handle: string): string {
            appChooser.unchoose(handle)
            return "ok"
        }

        /* the portal asking whether an app may do something */
        function permit(request: string): string {
            permission.permit(request)
            return "ok"
        }

        function unpermit(handle: string): string {
            permission.unpermit(handle)
            return "ok"
        }

        /* Bluetooth pairing and network passwords */
        function prompt(request: string): string {
            agentPrompt.prompt(request)
            return "ok"
        }

        function unprompt(id: string): string {
            agentPrompt.unprompt(id)
            return "ok"
        }

        /* set-wal hands over here once a palette is ready */
        function retheme(style: string, command: string): string {
            themeWave.run(style, command)
            return "ok"
        }

        function search(query: string): void {
            if (!shell.launcherOpen || shell.launcherMode !== "apps")
                shell.openLauncher("apps")
            shell.setLauncherQuery(query)
        }
    }

    /* file search for the "All" launcher mode — plocate runs debounced off
       the query and its results are merged with apps and the calculator */
    Process {
        id: fileProc
        property string query: ""
        stdout: StdioCollector {
            onStreamFinished: {
                if (!shell.launcherOpen || shell.launcherMode !== "apps" || fileProc.query !== shell.launcherQuery.trim())
                    return
                shell.fileResults = this.text.split("\n").filter(l => l.length > 0)
                shell.refreshLauncher()
            }
        }
    }

    Timer {
        id: fileSearchTimer
        interval: 180
        onTriggered: {
            /* plocate ANDs multiple patterns, so split into terms like the app
               search does; -b matches basenames and -i ignores case */
            fileProc.query = shell.launcherQuery.trim()
            fileProc.command = ["plocate", "-i", "-b", "-l", "12", "--"].concat(fileProc.query.split(/\s+/))
            fileProc.running = true
        }
    }

    function scheduleFileSearch() {
        fileSearchTimer.stop()
        fileProc.running = false
        fileResults = []
        if (launcherOpen && launcherMode === "apps" && launcherQuery.trim().length >= 2)
            fileSearchTimer.restart()
    }

    /* qalc fallback for the operation slot: the JS evaluator covers plain
       arithmetic instantly, and anything it can't parse (units, currency,
       hex, …) goes to libqalculate, debounced. Only numeric-looking queries
       are sent, since qalc happily reads bare words as units. */
    property string calcQuery: ""
    property string calcResult: ""

    Process {
        id: calcProc
        stdout: StdioCollector {
            onStreamFinished: {
                if (!shell.launcherOpen || shell.calcQuery !== shell.launcherQuery.trim())
                    return
                const text = this.text.replace(/\x1b\[[0-9;]*m/g, "").trim()
                shell.calcResult = text.replace(/\s*\n\s*/g, " ")
                shell.refreshLauncher()
            }
        }
    }

    Timer {
        id: calcTimer
        interval: 160
        onTriggered: {
            calcProc.command = ["qalc", "-t", "--color=0", "--", shell.calcQuery]
            calcProc.running = true
        }
    }

    function calcEligible() {
        const q = launcherQuery.trim()
        if (q.length < 2 || !/[0-9]/.test(q))
            return false
        /* if the JS evaluator already handles it, qalc adds nothing */
        return evalExpression(q) === null
    }

    function scheduleCalc() {
        calcTimer.stop()
        calcProc.running = false
        calcQuery = ""
        calcResult = ""
        if (launcherOpen && (launcherMode === "apps" || launcherMode === "calc") && calcEligible()) {
            calcQuery = launcherQuery.trim()
            calcTimer.restart()
        }
    }

    function operationItem() {
        const js = calcValueItem()
        if (js)
            return js
        const q = launcherQuery.trim()
        if (q.length > 0 && q === calcQuery && calcResult.length > 0)
            return {
                kind: "calc",
                title: calcResult,
                subtitle: q + "  ·  Enter copies",
                icon: "",
                copyText: calcResult
            }
        return null
    }

    function openLauncher(mode) {
        const target = launcherModes.some(m => m.id === mode) ? mode : "apps"
        if (launcherOpen && launcherScreen && !Quickshell.screens.includes(launcherScreen))
            launcherFinishClose()
        if (launcherOpen) {
            if (launcherClosing) {
                /* mid-close-animation: the toggle acts as a cancel */
                launcherClosing = false
                launcherCloseTimer.stop()
            } else if (launcherMode === target) {
                closeLauncher()
            }
            setLauncherMode(target)
            return
        }
        launcherMode = target
        launcherQuery = ""
        launcherIndex = 0
        /* Use the event stream for the active output. During startup or a
           reconnect, ask niri before mapping the exclusive keyboard surface. */
        launcherScreen = Quickshell.screens.find(s => s.name === focusedOutput) || null
        if (!launcherScreen)
            launcherScreenProc.running = true
        if (islandWindow) {
            islandWindow.powerOpen = false
            islandWindow.trayOpen = false
        }
        if (target === "windows" && !windowsSynced)
            windowProc.running = true
        scheduleFileSearch()
        scheduleCalc()
        launcherOpen = true
        if (target !== "apps" || !appIndex)
            refreshLauncher()
    }

    function closeLauncher() {
        if (!launcherOpen || launcherClosing)
            return
        /* Keep input until the panel finishes shrinking. */
        launcherClosing = true
        launcherCloseTimer.restart()
    }

    function setLauncherMode(mode) {
        if (mode === launcherMode)
            return
        launcherMode = mode
        launcherQuery = ""
        launcherIndex = 0
        if (mode === "windows" && !windowsSynced)
            windowProc.running = true
        scheduleFileSearch()
        scheduleCalc()
        refreshLauncher()
    }

    function setLauncherQuery(query) {
        const next = String(query)
        if (next === launcherQuery)
            return
        launcherQuery = next
        launcherIndex = 0
        scheduleFileSearch()
        scheduleCalc()
        refreshLauncher()
    }

    function cycleLauncherMode(step) {
        const at = launcherModes.findIndex(m => m.id === launcherMode)
        const next = (at + (step < 0 ? -1 : 1) + launcherModes.length) % launcherModes.length
        setLauncherMode(launcherModes[next].id)
    }

    function launcherMove(step) {
        const count = launcherItems.length
        if (count === 0)
            return
        launcherIndex = (launcherIndex + step + count) % count
    }

    /* Start an app in its own systemd scope. A plain child would share the
       shell's cgroup, and with it one set of resource limits
       and one OOM/accounting unit, with every other launched app. */
    function launchDetached(command, workingDirectory) {
        Quickshell.execDetached({
            command: ["systemd-run", "--user", "--scope", "--quiet", "--collect", "--slice=app.slice", "--", ...command],
            workingDirectory: workingDirectory || ""
        })
    }

    function launcherActivate(index) {
        if (index < 0 || index >= launcherItems.length)
            return
        const item = launcherItems[index]
        if (item.kind === "app") {
            const entry = DesktopEntries.byId(item.entryId)
            if (entry)
                launchDetached(entry.command, entry.workingDirectory)
        } else if (item.kind === "window") {
            /* let the overlay drop keyboard focus first, otherwise niri
               restores focus to the previously focused window */
            const id = item.windowId
            closeLauncher()
            launcherFocusTimer.windowId = id
            launcherFocusTimer.restart()
            return
        } else if (item.kind === "file") {
            launchDetached(["xdg-open", item.path])
        } else if (item.kind === "clipboard") {
            /* copy value back to clipboard and re-store to move to top */
            shell.closeLauncher()
            clipboardCopyTimer.value = item.copyText
            clipboardCopyTimer.filePath = item.copyFile || ""
            clipboardCopyTimer.restart()
            return
        } else if (item.kind === "action") {
            const act = item.action
            const arg = item.actionArg
            if (act === "capture") {
                captureScreen(arg)
                return
            }
            closeLauncher()
            if (act === "lock")
                runPower(["vitrina-lock"])
            else if (act === "suspend")
                runPower(["vitrina-lock-suspend"])
            else if (act === "reboot")
                runPower(["systemctl", "reboot"])
            else if (act === "shutdown")
                runPower(["systemctl", "poweroff"])
            else if (act === "nightlight")
                nightLightToggle.running = true
            else if (act === "dnd")
                setDnd(!dnd)
            else if (act === "caffeine")
                caffeineToggle.running = true
            else if (act === "record")
                record("toggle")
            else if (act === "timer")
                startTimer(arg, item.timerLabel || "Timer")
            else if (act === "settings")
                openSettings(arg)
            else if (act === "timer-cancel")
                cancelTimer()
            return
        } else if (item.copyText && item.copyText.length > 0) {
            Quickshell.clipboardText = item.copyText
        } else {
            return
        }
        closeLauncher()
    }

    function launcherNorm(text) {
        return String(text || "").toLowerCase()
    }

    function launcherTerms() {
        const q = launcherNorm(launcherQuery).trim()
        return q.length === 0 ? [] : q.split(/\s+/)
    }

    function launcherMatches(haystack, terms) {
        for (let i = 0; i < terms.length; i++) {
            if (!haystack.includes(terms[i]))
                return false
        }
        return true
    }

    function refreshLauncher() {
        if (!launcherOpen)
            return
        if (launcherMode === "apps") {
            launcherItems = everythingLauncherItems()
            launcherHint = "No apps, files or math match."
        } else if (launcherMode === "windows") {
            launcherItems = windowLauncherItems()
            launcherHint = !windowsSynced && windowProc.running ? "Loading windows…" : "No windows match."
        } else if (launcherMode === "calc") {
            launcherItems = calcLauncherItems()
            launcherHint = "Type an expression — e.g. (12 + 3) * 4 or sqrt(2). Enter copies the result."
        } else if (launcherMode === "emoji") {
            launcherItems = emojiData ? rankedLauncherItems(emojiData, 200) : []
            launcherHint = !emojiData ? "Loading emoji…" : emojiData.length ? "No emoji match." : "Emoji dataset is not installed yet."
        } else if (launcherMode === "clipboard") {
            launcherItems = clipboardLauncherItems()
            launcherHint = "No clipboard history entries match."
        }
        if (launcherIndex >= launcherItems.length)
            launcherIndex = Math.max(0, launcherItems.length - 1)
    }

    property var appIconCache: Object.create(null)

    function resolveAppIcon(iconName) {
        if (!iconName || iconName.length === 0)
            return ""
        if (appIconCache[iconName] === undefined)
            appIconCache[iconName] = Quickshell.iconPath(iconName, true)
        return appIconCache[iconName]
    }

    property var appIndex: null

    /* Keep the alphabetical order across searches, then collect matches in
       priority order without sorting or rebuilding the rows on every key. */
    function rankedLauncherItems(index, limit) {
        const query = launcherNorm(launcherQuery).trim()
        if (!query)
            return index.slice(0, limit).map(row => row.item)
        const terms = query.split(/\s+/)
        const prefixes = []
        const titles = []
        const others = []
        for (let i = 0; i < index.length; i++) {
            const row = index[i]
            if (!launcherMatches(row.haystack, terms))
                continue
            const group = row.name.startsWith(query) ? prefixes : row.name.includes(query) ? titles : others
            if (group.length < limit)
                group.push(row.item)
            if (prefixes.length === limit)
                return prefixes
        }
        return prefixes.concat(titles, others).slice(0, limit)
    }

    function appLauncherItems() {
        if (!appIndex) {
            const rows = []
            for (const entry of DesktopEntries.applications.values) {
                if (entry.noDisplay)
                    continue
                rows.push({
                    name: launcherNorm(entry.name),
                    haystack: launcherNorm([entry.name, entry.genericName, entry.comment, entry.id, entry.keywords.join(" "), entry.categories.join(" ")].join(" ")),
                    item: {
                        kind: "app",
                        entryId: entry.id,
                        title: entry.name,
                        subtitle: entry.genericName || entry.comment,
                        icon: entry.icon
                    }
                })
            }
            appIndex = rows.sort((a, b) => a.item.title.localeCompare(b.item.title))
        }
        return rankedLauncherItems(appIndex, launcherQuery.trim() ? 12 : 200)
    }

    function actionLauncherItems() {
        const query = launcherNorm(launcherQuery).trim()
        if (query.length === 0)
            return []
        const out = []
        const timerM = query.match(/^(?:timer|t|pomodoro)\s+(.+)$/)
        if (timerM) {
            const secs = parseTimerDuration(timerM[1])
            if (secs > 0) {
                out.push({
                    kind: "action",
                    action: "timer",
                    actionArg: secs,
                    timerLabel: "Timer",
                    title: "Start " + fmtDuration(secs) + " timer",
                    subtitle: "Countdown in the top pill",
                    icon: ""
                })
            }
        }
        const terms = launcherTerms()
        const catalog = [
            { title: "Appearance", subtitle: "Settings  ·  Wallpaper, light and dark", keys: "appearance wallpaper theme dark light settings", action: "settings", actionArg: "appearance" },
            { title: "Network", subtitle: "Settings  ·  Wi-Fi and addresses", keys: "network wifi wi-fi internet settings ip", action: "settings", actionArg: "network" },
            { title: "Bluetooth", subtitle: "Settings  ·  Pair and connect devices", keys: "bluetooth pair headphones settings", action: "settings", actionArg: "bluetooth" },
            { title: "Displays", subtitle: "Settings  ·  Brightness and night light", keys: "displays monitor screen brightness settings", action: "settings", actionArg: "displays" },
            { title: "Sound", subtitle: "Settings  ·  Speakers, microphone and apps", keys: "sound audio volume speaker microphone settings", action: "settings", actionArg: "sound" },
            { title: "Notifications", subtitle: "Settings  ·  Choose which apps may pop up", keys: "notifications quiet settings", action: "settings", actionArg: "notifications" },
            { title: "Mouse and Keyboard", subtitle: "Settings  ·  Speed, scrolling, layout", keys: "mouse keyboard touchpad pointer layout language input settings", action: "settings", actionArg: "input" },
            { title: "Default Apps", subtitle: "Settings  ·  What opens what, and what starts by itself", keys: "apps default startup autostart open with browser settings", action: "settings", actionArg: "apps" },
            { title: "Power", subtitle: "Settings  ·  When to lock, turn off the screen and sleep", keys: "power lock sleep screen idle timeout settings", action: "settings", actionArg: "power" },
            { title: "Updates", subtitle: "Settings  ·  Install updates or go back", keys: "update upgrade version rollback changelog settings", action: "settings", actionArg: "updates" },
            { title: "Shortcuts", subtitle: "Settings  ·  Every keyboard shortcut", keys: "shortcuts keyboard hotkeys keys help settings", action: "settings", actionArg: "shortcuts" },
            { title: "This Computer", subtitle: "Settings  ·  Storage, memory and what is inside", keys: "about this computer storage memory disk specs system info settings", action: "settings", actionArg: "computer" },
            { title: "Lock Screen", subtitle: "System  ·  Lock session", keys: "lock screen hyprlock", action: "lock" },
            { title: "Sleep", subtitle: "System  ·  Lock and sleep", keys: "suspend sleep", action: "suspend" },
            { title: "Restart", subtitle: "System  ·  Close everything and start again", keys: "reboot restart", action: "reboot" },
            { title: "Shut Down", subtitle: "System  ·  Turn the computer off", keys: "shutdown poweroff halt", action: "shutdown" },
            { title: nightLight ? "Turn Off Night Light" : "Turn On Night Light", subtitle: "Controls  ·  Color temperature", keys: "night light sunset redshift", action: "nightlight" },
            { title: dnd ? "Turn Off Quiet" : "Turn On Quiet", subtitle: "Controls  ·  Notifications wait in the menu", keys: "quiet silence dnd do not disturb mute notifications", action: "dnd" },
            { title: caffeine ? "Let the Screen Sleep" : "Stay Awake", subtitle: "Controls  ·  Keep the screen on", keys: "caffeine awake inhibit idle", action: "caffeine" },
            { title: recording ? "Stop Screen Recording" : "Start Screen Recording", subtitle: "Recording  ·  The main monitor", keys: "record recording screen video", action: "record" },
            { title: "Screenshot an Area", subtitle: "Screenshot  ·  Choose with the mouse", keys: "screenshot region area capture snip", action: "capture", actionArg: "region" },
            { title: "Screenshot the Screen", subtitle: "Screenshot  ·  Everything on this monitor", keys: "screenshot screen full monitor capture", action: "capture", actionArg: "screen" },
            { title: "Screenshot a Window", subtitle: "Screenshot  ·  The one you are using", keys: "screenshot window capture", action: "capture", actionArg: "window" },
            { title: "Color Picker", subtitle: "Screenshot  ·  Copy a colour from the screen", keys: "color picker eyedropper hex hyprpicker", action: "capture", actionArg: "color" },
            { title: "Start Pomodoro (25m)", subtitle: "Timer  ·  25 minute focus countdown", keys: "pomodoro timer focus 25m", action: "timer", actionArg: 1500, timerLabel: "Pomodoro" }
        ]
        if (timerRemaining > 0)
            catalog.push({ title: "Cancel Timer", subtitle: "Timer  ·  Stop active countdown", keys: "cancel stop timer", action: "timer-cancel" })
        for (let i = 0; i < catalog.length; i++) {
            const c = catalog[i]
            if (launcherMatches(c.keys + " " + launcherNorm(c.title), terms)) {
                out.push({
                    kind: "action",
                    action: c.action,
                    actionArg: c.actionArg || "",
                    timerLabel: c.timerLabel || "",
                    title: c.title,
                    subtitle: c.subtitle,
                    icon: ""
                })
            }
        }
        return out
    }

    /* the "All" mode: calculator result (if any), system actions, apps, then
       files, all in one ranked list — the Spotlight-like behaviour */
    function everythingLauncherItems() {
        const query = launcherNorm(launcherQuery).trim()
        const out = []
        const calc = operationItem()
        if (calc)
            out.push(calc)
        if (query.length > 0)
            out.push.apply(out, actionLauncherItems().slice(0, 4))
        out.push.apply(out, appLauncherItems())
        out.push.apply(out, fileLauncherItems())
        return out
    }

    function fileLauncherItems() {
        const out = []
        for (let i = 0; i < fileResults.length; i++) {
            const path = fileResults[i]
            const base = path.split("/").pop()
            out.push({
                kind: "file",
                path: path,
                title: base,
                subtitle: path.slice(0, Math.max(0, path.length - base.length - 1)),
                icon: resolveAppIcon("text-x-generic")
            })
        }
        return out
    }

    function windowLauncherItems() {
        const terms = launcherTerms()
        const out = []
        const windows = windowsSynced ? niriWindows : windowData
        for (const win of windows) {
            const focused = windowsSynced ? win.id === focusedWindowId : win.is_focused
            const title = win.title && win.title.length > 0 ? win.title : (win.app_id || "Untitled")
            const app = win.app_id || ""
            if (!launcherMatches(launcherNorm(title + " " + app), terms))
                continue
            let icon = ""
            if (app.length > 0) {
                const entry = DesktopEntries.heuristicLookup(app)
                if (entry && entry.icon.length > 0)
                    icon = resolveAppIcon(entry.icon)
                if (icon.length === 0)
                    icon = resolveAppIcon(app)
            }
            out.push({
                kind: "window",
                windowId: win.id,
                title: title,
                focused: focused,
                subtitle: app + (focused ? "  ·  focused" : ""),
                icon: icon
            })
        }
        out.sort((a, b) => b.focused - a.focused || a.title.localeCompare(b.title))
        return out
    }

    function clipboardLauncherItems() {
        const terms = launcherTerms()
        let entries = clipboardHist
        if (terms.length > 0) {
            entries = entries.filter(entry => launcherMatches(entry.haystack, terms))
            entries.sort((a, b) => a.display.localeCompare(b.display))
        }
        return entries.slice(0, 100).map(x => ({
            kind: "clipboard",
            title: x.display.length > 80 ? x.display.slice(0, 80) + "…" : x.display,
            subtitle: x.filePath.length > 0 ? "image" : "text",
            /* file:// thumbnails so images are recognisable in the list */
            icon: x.filePath.length > 0 ? "file://" + x.filePath : "",
            copyText: x.value,
            copyFile: x.filePath
        }))
    }

    function calcValueItem() {
        const expression = launcherQuery.trim()
        if (expression.length === 0)
            return null
        const value = evalExpression(expression)
        if (value === null || !isFinite(value))
            return null
        const result = fmtNumber(value)
        return {
            kind: "calc",
            title: result,
            subtitle: expression + "  ·  Enter copies",
            icon: "",
            copyText: result
        }
    }

    function calcLauncherItems() {
        const expression = launcherQuery.trim()
        if (expression.length === 0)
            return []
        const item = operationItem()
        if (item)
            return [item]
        if (expression === calcQuery)
            return [{
                kind: "calc-pending",
                title: "…",
                subtitle: expression,
                icon: "",
                copyText: ""
            }]
        return [{
            kind: "calc-error",
            title: "Invalid expression",
            subtitle: "Try (12 + 3) * 4, sqrt(2) or 120 ars to usd",
            icon: "",
            copyText: ""
        }]
    }

    function fmtNumber(value) {
        const abs = Math.abs(value)
        if (abs !== 0 && (abs >= 1e12 || abs < 1e-9))
            return value.toExponential(8).replace(/\.?0+e/, "e")
        const rounded = Math.round(value * 1e10) / 1e10
        return String(rounded)
    }

    /* small recursive-descent evaluator: + - * / ^, parentheses, implicit
       multiplication, postfix %, constants and the usual math functions */
    function evalExpression(input) {
        const src = String(input)
            .replace(/×/g, "*")
            .replace(/÷/g, "/")
            .replace(/−/g, "-")
            .replace(/π/g, "pi")
            .toLowerCase()
        let pos = 0

        function fail() {
            throw new Error("invalid expression")
        }

        function skip() {
            while (pos < src.length && /\s/.test(src.charAt(pos)))
                pos++
        }

        function peek() {
            skip()
            return src.charAt(pos)
        }

        function consume(ch) {
            skip()
            if (src.charAt(pos) !== ch)
                return false
            pos++
            return true
        }

        function parseNumber() {
            skip()
            const start = pos
            while (pos < src.length && /[0-9.]/.test(src.charAt(pos)))
                pos++
            if (start === pos)
                fail()
            const number = parseFloat(src.slice(start, pos))
            if (!isFinite(number))
                fail()
            return number
        }

        function parseIdentifier() {
            skip()
            const start = pos
            while (pos < src.length && /[a-z0-9_]/i.test(src.charAt(pos)))
                pos++
            return src.slice(start, pos).toLowerCase()
        }

        function callFunction(name, args) {
            const first = args.length > 0 ? args[0] : 0
            switch (name) {
            case "sqrt":
                return Math.sqrt(first)
            case "cbrt":
                return Math.cbrt(first)
            case "abs":
                return Math.abs(first)
            case "floor":
                return Math.floor(first)
            case "ceil":
                return Math.ceil(first)
            case "round":
                return Math.round(first)
            case "sin":
                return Math.sin(first)
            case "cos":
                return Math.cos(first)
            case "tan":
                return Math.tan(first)
            case "asin":
                return Math.asin(first)
            case "acos":
                return Math.acos(first)
            case "atan":
                return Math.atan(first)
            case "log":
                return args.length > 1 ? Math.log(args[1]) / Math.log(first) : Math.log10(first)
            case "ln":
                return Math.log(first)
            case "exp":
                return Math.exp(first)
            case "pow":
                return Math.pow(first, args.length > 1 ? args[1] : 2)
            case "min":
                return Math.min.apply(null, args)
            case "max":
                return Math.max.apply(null, args)
            case "hypot":
                return Math.hypot.apply(null, args)
            default:
                fail()
            }
        }

        function parsePrimary() {
            skip()
            const ch = src.charAt(pos)
            if (ch === "(") {
                pos++
                const value = parseExpr()
                if (!consume(")"))
                    fail()
                return value
            }
            if (/[0-9.]/.test(ch)) {
                let value = parseNumber()
                if (peek() === "%") {
                    pos++
                    value /= 100
                }
                return value
            }
            const ident = parseIdentifier()
            if (ident.length === 0)
                fail()
            if (ident === "pi")
                return Math.PI
            if (ident === "e")
                return Math.E
            if (ident === "tau")
                return Math.PI * 2
            if (peek() === "(") {
                pos++
                const args = []
                if (peek() !== ")") {
                    args.push(parseExpr())
                    while (consume(","))
                        args.push(parseExpr())
                }
                if (!consume(")"))
                    fail()
                return callFunction(ident, args)
            }
            fail()
        }

        function startsPrimary() {
            const ch = peek()
            return ch === "(" || /[0-9.]/.test(ch) || /[a-z]/i.test(ch)
        }

        function parsePower() {
            const base = parsePrimary()
            if (consume("^"))
                return Math.pow(base, parseUnary())
            return base
        }

        function parseUnary() {
            skip()
            if (consume("-"))
                return -parseUnary()
            if (consume("+"))
                return parseUnary()
            return parsePower()
        }

        function parseTerm() {
            let value = parseUnary()
            while (true) {
                const ch = peek()
                if (ch === "*") {
                    pos++
                    value *= parseUnary()
                } else if (ch === "/") {
                    pos++
                    const divisor = parseUnary()
                    if (divisor === 0)
                        fail()
                    value /= divisor
                } else if (startsPrimary()) {
                    value *= parseUnary()
                } else {
                    break
                }
            }
            return value
        }

        function parseExpr() {
            let value = parseTerm()
            while (true) {
                const ch = peek()
                if (ch === "+") {
                    pos++
                    value += parseTerm()
                } else if (ch === "-") {
                    pos++
                    value -= parseTerm()
                } else {
                    break
                }
            }
            return value
        }

        try {
            if (src.trim().length === 0)
                return null
            const value = parseExpr()
            skip()
            if (pos !== src.length || !isFinite(value))
                return null
            return value
        } catch (e) {
            return null
        }
    }

    function launcherFinishClose() {
        launcherOpen = false
        launcherClosing = false
        launcherQuery = ""
        scheduleFileSearch()
        scheduleCalc()
        launcherIndex = 0
        prepareLauncher()
    }

    Timer {
        id: launcherCloseTimer
        interval: Motion.launcherClose + 20 // let the panel finish shrinking
        onTriggered: shell.launcherFinishClose()
    }

    Timer {
        id: launcherFocusTimer
        property int windowId: 0
        /* Wait for niri to return keyboard focus after the close animation. */
        interval: launcherCloseTimer.interval + 80
        onTriggered: {
            if (windowId > 0)
                Quickshell.execDetached(["sh", "-c", `${shell.niriSockInit} exec niri msg action focus-window --id ${windowId}`])
        }
    }

    // The first icon lookup builds Qt's theme cache. Do it before the first
    // keypress, then keep the default rows ready between openings.
    function prepareLauncher() {
        if (launcherOpen)
            return
        launcherMode = "apps"
        launcherItems = appLauncherItems()
        launcherHint = "No apps, files or math match."
        for (const item of launcherItems.slice(0, 6))
            resolveAppIcon(item.icon)
    }

    Timer {
        id: launcherWarmup
        interval: 100
        running: true
        onTriggered: shell.prepareLauncher()
    }

    Connections {
        target: DesktopEntries
        function onApplicationsChanged() {
            shell.appIndex = null
            shell.appIconCache = Object.create(null)
            if (shell.launcherOpen && shell.launcherMode === "apps")
                shell.refreshLauncher()
            else
                launcherWarmup.restart()
        }
    }

    Process {
        id: launcherScreenProc
        command: ["sh", "-c", `${shell.niriSockInit} exec niri msg --json focused-output`]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                let name = ""
                try {
                    name = JSON.parse(this.text).name || ""
                } catch (e) {
                    name = ""
                }
                if (shell.launcherOpen && !shell.launcherScreen)
                    shell.launcherScreen = Quickshell.screens.find(s => s.name === name) || shell.mainScreen
            }
        }
    }

    Process {
        id: windowProc
        command: ["sh", "-c", `${shell.niriSockInit} exec niri msg --json windows`]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                let list = []
                try {
                    list = JSON.parse(this.text)
                } catch (e) {
                    list = []
                }
                shell.windowData = Array.isArray(list) ? list : []
                if (shell.launcherOpen && shell.launcherMode === "windows")
                    shell.refreshLauncher()
            }
        }
    }

    Process {
        id: notifWindowProc
        command: ["sh", "-c", `${shell.niriSockInit} exec niri msg --json windows`]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                let list = []
                try {
                    list = JSON.parse(this.text)
                } catch (e) {
                    list = []
                }
                const needle = shell.notifTarget.toLowerCase()
                shell.notifTarget = ""
                let win = null
                for (let i = 0; i < list.length; i++) {
                    const hay = ((list[i].app_id || "") + " " + (list[i].title || "")).toLowerCase()
                    if (needle.length > 0 && hay.indexOf(needle) >= 0) {
                        win = list[i]
                        break
                    }
                }
                if (win)
                    Quickshell.execDetached(["sh", "-c", `${shell.niriSockInit} exec niri msg action focus-window --id ${win.id}`])
            }
        }
    }

    WorkerScript {
        id: emojiIndex
        source: "EmojiIndex.mjs"
        onMessage: rows => {
            shell.emojiData = rows
            if (shell.launcherOpen && shell.launcherMode === "emoji")
                shell.refreshLauncher()
        }
    }

    FileView {
        path: `${Quickshell.env("HOME")}/.local/share/vitrina/emojis.txt`
        printErrors: false
        onLoaded: emojiIndex.sendMessage(text())
        onLoadFailed: {
            shell.emojiData = []
            if (shell.launcherOpen && shell.launcherMode === "emoji")
                shell.refreshLauncher()
        }
    }

    /* clipboard history is served by clipse (https://github.com/savedra1/clipse),
       which stores entries as JSON in ~/.config/clipse/clipboard_history.json.
       The FileView below watches that file so entries are always current. */
    FileView {
        id: clipboardFile
        path: `${Quickshell.env("HOME")}/.config/clipse/clipboard_history.json`
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            const out = []
            try {
                const data = JSON.parse(this.text())
                const entries = data.clipboardHistory
                if (Array.isArray(entries)) {
                    for (let i = 0; i < entries.length; i++) {
                        const entry = entries[i]
                        if (entry.value && entry.value.length > 0) {
                            out.push({
                                value: entry.value,
                                display: entry.value.replace(/\n/g, " ").trim(),
                                haystack: launcherNorm(entry.value),
                                /* clipse stores images as "📷 name.png" in value
                                   and the real file in filePath ("null" for text) */
                                filePath: entry.filePath && entry.filePath !== "null" ? entry.filePath : ""
                            })
                        }
                    }
                }
            } catch (e) {
                /* JSON parse may fail while clipse is writing; keep old data */
                return
            }
            shell.clipboardHist = out
            if (shell.launcherOpen && shell.launcherMode === "clipboard")
                shell.refreshLauncher()
        }
        onLoadFailed: {
            shell.clipboardHist = []
            if (shell.launcherOpen && shell.launcherMode === "clipboard")
                shell.refreshLauncher()
        }
    }

    Timer {
        id: clipboardCopyTimer
        property string value: ""
        property string filePath: ""
        interval: launcherCloseTimer.interval + 60 /* drop keyboard focus first */
        onTriggered: {
            if (filePath.length > 0)
                /* image entry: put the real PNG on the clipboard rather than
                   the "📷 name.png" placeholder text, then re-store via clipse
                   so it surfaces to the top of history. Fall back to the text
                   if the backing file was cleaned up. */
                Quickshell.execDetached(["sh", "-c", `if [ -f "$1" ]; then wl-copy -t image/png < "$1"; clipse -wl-store < "$1"; else printf '%s' "$2" | wl-copy; printf '%s' "$2" | clipse -wl-store; fi`, "--", filePath, value])
            else if (value.length > 0)
                /* write the historic value back to the clipboard and
                   re-store via clipse so it surfaces to the top of history */
                Quickshell.execDetached(["sh", "-c", `printf '%s' "$1" | wl-copy; printf '%s' "$1" | clipse -wl-store`, "--", value])
        }
    }

    property bool hasPlayer: false
    property bool isPlaying: false
    property real mprisPos: 0
    property real mprisAt: 0
    property string playerName: ""
    property string lastActivePlayer: ""
    property var activePlayer: null
    property string artistName: ""
    property string trackName: ""
    property var players: []
    /* unread is only ever about a notification that still exists, so one that
       is dismissed, expired or closed by its app takes the mark with it */
    property var unreadIds: ({})
    readonly property bool hasUnread: ns.trackedNotifications.values.some(n => unreadIds[n.id] === true)

    function markRead(n) {
        const next = Object.assign({}, unreadIds)
        if (n)
            delete next[n.id]
        unreadIds = n ? next : ({})
    }
    property real lastMpris: 0

    /* lyrics for the header and the Media tab, fetched from lrclib.net and
       matched by Lyrics.js. lyricsTrack is the track they belong to, so
       pausing/resuming never refetches. lyricsSynced is false when only the
       words are known; those show in the Media tab but never in the header.
       lyricIndex is -1 before the first line. */
    property var lyricsTrack: null
    property var lyrics: []
    property bool lyricsSynced: false
    property int lyricsTries: 0
    property int lyricIndex: -1
    /* playhead in seconds, for the word-by-word lighting in LyricsView */
    property real lyricPos: 0
    readonly property string lyricLine: (isPlaying && lyricsSynced && lyricIndex >= 0 && lyricIndex < lyrics.length) ? lyrics[lyricIndex].text : ""
    /* how much of lyricLine has been sung, null without word timing */
    readonly property var lyricSung: lyricLine.length > 0 ? Lyrics.sungText(lyrics[lyricIndex], lyricPos) : null

    function clearAll() {
        const vals = []
        const live = ns.trackedNotifications.values
        for (let i = 0; i < live.length; i++)
            vals.push(live[i])
        for (let i = 0; i < vals.length; i++)
            vals[i].dismiss()
    }

    function activateNotification(n) {
        if (!n)
            return false
        const acts = n.actions || []
        for (let i = 0; i < acts.length; i++) {
            if (acts[i].identifier === "default") {
                acts[i].invoke()
                return true
            }
        }
        if (acts.length === 1) {
            acts[0].invoke()
            return true
        }
        return false
    }

    function focusNotificationApp(n) {
        if (!n)
            return false
        const entry = (n.desktopEntry || "").replace(/\.desktop$/, "")
        notifTarget = entry.length > 0 ? entry : (n.appName || "")
        if (notifTarget.length === 0)
            return false
        if (islandWindow)
            islandWindow.closeOverlays()
        notifWindowProc.running = false
        notifWindowProc.running = true
        return true
    }

    function handleNotificationClick(n) {
        if (activateNotification(n))
            return true
        if (n && (n.actions || []).length === 0)
            return focusNotificationApp(n)
        return false
    }

    function pc(args, player) {
        const targetName = player && player.length > 0 ? player : playerName
        const target = targetName.length > 0 ? ["-p", targetName] : []
        if (targetName.length > 0)
            lastActivePlayer = targetName
        if (args[0] === "play-pause" && (targetName.length === 0 || targetName === playerName)) {
            /* hold the position reached so far, so the lyric does not jump
               while the next playerctl poll is still 800ms away */
            mprisPos = playerPos()
            mprisAt = Date.now()
            isPlaying = !isPlaying
        }
        lastMpris = Date.now()
        pctlCmd.running = false
        pctlCmd.command = ["playerctl", ...target, ...args]
        pctlCmd.running = true
        mprisFast.restart()
    }

    function seek(player, sec) {
        if (!(sec >= 0))
            return
        if (player && player.length > 0)
            lastActivePlayer = player
        /* jump the lyric clock to the seek target immediately instead of
           drifting from the pre-seek position until the next poll */
        mprisPos = sec
        mprisAt = Date.now()
        lastMpris = Date.now()
        pctlCmd.running = false
        pctlCmd.command = ["playerctl", "-p", player, "position", String(Math.round(sec))]
        pctlCmd.running = true
        mprisFast.restart()
    }

    Timer {
        id: mprisFast
        interval: 350
        onTriggered: mprisPoll.running = true
    }

    Timer {
        interval: 1000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: mprisPoll.running = true
    }

    /* the player position now: the last polled one, drifted forward while
       playing so a line flips at its timestamp and not at the next poll */
    function playerPos() {
        return mprisPos + (isPlaying ? (Date.now() - mprisAt) / 1000 : 0)
    }

    /* keeps ticking while paused with the island open, so seeking there still
       moves the highlighted line */
    Timer {
        id: lyricTick
        /* a quarter second is fine for lines but visibly late for words */
        interval: shell.lyricSung !== null ? 50 : 250
        running: shell.lyricsSynced && (shell.isPlaying || shell.islandExpanded)
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            shell.lyricPos = shell.playerPos()
            shell.lyricIndex = Lyrics.indexAt(shell.lyrics, shell.lyricPos)
        }
    }

    /* Browsers (qutebrowser publishes as chromium, plus firefox et al.)
       expose MPRIS for every video tab. Music web apps (YouTube Music,
       Spotify Web, Bandcamp, Navidrome, ...) set xesam:album while regular
       videos leave it blank, so require an album (or a YouTube "- Topic"
       art-track artist) before treating a browser tab as music. */
    function isBrowserPlayer(name) {
        const base = String(name || "").split(".")[0].toLowerCase()
        return base === "chromium" || base === "chrome" || base === "firefox"
            || base === "qutebrowser" || base === "librewolf" || base === "zen"
            || base === "floorp" || base === "brave" || base === "vivaldi"
            || base === "opera" || base === "plasma-browser-integration"
    }

    function isMusicEntry(entry) {
        if (!isBrowserPlayer(entry.name))
            return true
        return entry.album.trim().length > 0 || /\s-\s*topic$/i.test(entry.artist.trim())
    }

    Process {
        id: mprisPoll
        command: ["playerctl", "-a", "metadata", "--format", "{{playerInstance}}|{{status}}|{{position}}|{{mpris:length}}|{{artist}}|{{album}}|{{mpris:artUrl}}|{{title}}"]
        stdout: StdioCollector {
            onStreamFinished: {
                const lines = this.text.split("\n").filter(l => l.trim().length > 0)
                const rawPlayers = []
                let playing = null
                let playingLast = null
                let lastEntry = null
                let paused = null
                for (let i = 0; i < lines.length; i++) {
                    const parts = lines[i].split("|")
                    const entry = {
                        name: parts[0] ?? "",
                        artist: parts[4] ?? "",
                        album: parts[5] ?? "",
                        art: parts[6] ?? "",
                        title: parts.slice(7).join("|"),
                        playing: parts[1] === "Playing",
                        paused: parts[1] === "Paused",
                        position: (parseFloat(parts[2]) || 0) / 1e6,
                        length: (parseFloat(parts[3]) || 0) / 1e6
                    }
                    if (!shell.isMusicEntry(entry))
                        continue
                    rawPlayers.push(entry)
                    if (entry.playing) {
                        if (playing === null)
                            playing = entry
                        if (entry.name === shell.lastActivePlayer && playingLast === null)
                            playingLast = entry
                    }
                    if (entry.name === shell.lastActivePlayer && lastEntry === null)
                        lastEntry = entry
                    if (paused === null && entry.paused)
                        paused = entry
                }
                const chosen = playingLast ?? playing ?? lastEntry ?? paused ?? (rawPlayers.length > 0 ? rawPlayers[0] : null)
                if (playingLast || playing)
                    shell.lastActivePlayer = (playingLast ?? playing).name
                /* keep the active/playing player first so the hover mini-player
                   and newly opened music card bind to it instead of D-Bus order */
                const sorted = rawPlayers.slice().sort((a, b) => {
                    if (chosen) {
                        if (a === chosen)
                            return -1
                        if (b === chosen)
                            return 1
                    }
                    if (a.playing !== b.playing)
                        return a.playing ? -1 : 1
                    if (a.paused !== b.paused)
                        return a.paused ? -1 : 1
                    return 0
                })
                shell.players = sorted.slice(0, 6)
                shell.activePlayer = chosen
                if (Date.now() - shell.lastMpris < 800)
                    return
                shell.hasPlayer = chosen !== null && chosen.title.length > 0
                shell.isPlaying = chosen ? chosen.playing : false
                shell.mprisPos = chosen ? chosen.position : 0
                shell.mprisAt = Date.now()
                shell.playerName = chosen ? chosen.name : ""
                shell.artistName = chosen ? String(chosen.artist || "") : ""
                shell.trackName = chosen ? String(chosen.title || "") : ""
                shell.scheduleLyrics(chosen)
            }
        }
    }

    Process {
        id: pctlCmd
    }

    Process {
        id: lyricsProc
        /* the track this request was made for; the answer is dropped if the
           player has moved on, so it can never paint over the current one */
        property var track: null
        property bool restart: false
        stdout: StdioCollector {
            onStreamFinished: {
                if (lyricsProc.track === null || lyricsProc.track !== shell.lyricsTrack)
                    return
                const res = Lyrics.parseResponses(this.text)
                if (!res.answered) {
                    /* offline or lrclib is down, which is not "no lyrics" */
                    if (shell.lyricsTries < 3)
                        lyricsRetry.restart()
                    return
                }
                const found = Lyrics.pick(lyricsProc.track, res.entries)
                shell.showLyrics(found)
                if ((found === null || !found.worded) && shell.pref("vitrina.extraLyrics") === true)
                    shell.fetchExtraLyrics(lyricsProc.track, res.entries, found)
            }
        }
        onExited: {
            if (restart) {
                restart = false
                Qt.callLater(shell.fetchLyrics)
            }
        }
    }

    /* the sources besides lrclib, asked only when it has no word timing */
    Process {
        id: extraLyricsProc
        property var track: null
        property var entries: []
        property var shown: null
        property var next: null
        stdout: StdioCollector {
            onStreamFinished: {
                if (extraLyricsProc.track !== shell.lyricsTrack || extraLyricsProc.next !== null)
                    return
                const extra = Lyrics.parseResponses(this.text).entries
                const found = Lyrics.pick(extraLyricsProc.track, extraLyricsProc.entries.concat(extra))
                const shown = extraLyricsProc.shown
                /* only worth swapping in if it is better timed */
                if (found !== null && (found.worded || shown === null || (found.synced && !shown.synced)))
                    shell.showLyrics(found)
            }
        }
        onExited: {
            if (next !== null)
                Qt.callLater(() => {
                    const n = next
                    next = null
                    shell.fetchExtraLyrics(n.track, n.entries, n.shown)
                })
        }
    }

    function fetchExtraLyrics(track, entries, shown) {
        const request = Lyrics.extraRequest(track)
        if (request.length === 0 || track !== lyricsTrack)
            return
        if (extraLyricsProc.running) {
            extraLyricsProc.next = { track: track, entries: entries, shown: shown }
            extraLyricsProc.running = false
            return
        }
        extraLyricsProc.track = track
        extraLyricsProc.entries = entries
        extraLyricsProc.shown = shown
        extraLyricsProc.command = ["vitrina-lyrics", request]
        extraLyricsProc.running = true
    }

    function showLyrics(found) {
        lyricIndex = -1
        lyricsSynced = found !== null && found.synced
        lyrics = found ? found.lines : []
    }

    /* browsers publish a new title before the matching duration, and flick
       through ads and previews. Every change restarts this, so only a track
       that has settled is looked up. */
    Timer {
        id: lyricsSettle
        interval: 1500
        onTriggered: shell.fetchLyrics()
    }

    Timer {
        id: lyricsRetry
        interval: 20000
        onTriggered: shell.fetchLyrics()
    }

    function fetchLyrics() {
        if (lyricsProc.running) {
            /* a request for the previous track: stop it, onExited comes back */
            lyricsProc.restart = true
            lyricsProc.running = false
            return
        }
        const urls = lyricsTrack ? Lyrics.urls(lyricsTrack) : []
        if (urls.length === 0)
            return
        lyricsTries++
        lyricsProc.track = lyricsTrack
        /* lrclib asks every client to identify itself with a User-Agent. The
           newline after each response is what parseResponses() splits on. */
        lyricsProc.command = ["curl", "-sf", "--retry", "2", "--max-time", "10", "-w", "\n", "-H", "User-Agent: vitrina/1.0 (frogix quickshell)", "--", ...urls]
        lyricsProc.running = true
    }

    function scheduleLyrics(player) {
        const has = player !== null && player.title.length > 0
        const old = lyricsTrack
        /* the length is part of the identity: it is what tells recordings
           apart, and it may be corrected a moment after the title changes */
        if (has ? (old !== null && old.title === player.title && old.artist === player.artist && Math.abs(old.length - player.length) < 2) : old === null)
            return
        lyricsTrack = has ? { title: player.title, artist: player.artist, album: player.album, length: player.length } : null
        lyrics = []
        lyricsSynced = false
        lyricIndex = -1
        lyricsTries = 0
        lyricsRetry.stop()
        if (has)
            lyricsSettle.restart()
        else
            lyricsSettle.stop()
    }

    /* seconds until the next line is displayed */
    function lyricRemaining() {
        if (lyricIndex < 0 || lyricIndex + 1 >= lyrics.length)
            return 0
        return Math.max(0, lyrics[lyricIndex + 1].time - playerPos())
    }

    function runPower(cmd) {
        powerCmd.running = false
        powerCmd.command = cmd
        powerCmd.running = true
    }

    Process {
        id: powerCmd
    }

    property bool wifiOn: true
    property string wifiDev: ""           // empty without a wireless card

    Process {
        command: ["sh", "-c", "for d in /sys/class/net/*/wireless; do [ -e \"$d\" ] && basename \"$(dirname \"$d\")\" && break; done"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: {
                shell.wifiDev = this.text.trim()
                wifiNetsProc.running = true
            }
        }
    }
    property string wifiSsid: ""
    property bool btOn: false
    property string connDev: ""
    property string connAddr: ""
    property string tsIp: ""
    property var wifiNets: []
    property var btDevices: []
    property bool osdVisible: false
    property bool osdArmed: false
    property bool brightSeen: false
    property string osdKind: "volume"
    property real osdValue: 0
    property bool osdMuted: false
    property string osdIcon: ""
    property string osdLabel: ""

    Timer {
        id: osdArmTimer
        interval: 1500
        running: true
        onTriggered: shell.osdArmed = true
    }

    function showToggleOsd(icon, label, active) {
        shell.osdKind = "toggle"
        shell.osdIcon = icon
        shell.osdLabel = label
        shell.osdMuted = !active
        shell.osdVisible = true
        osdTimer.restart()
    }

    /* brightness OSD — the vitrina-bright script writes the value here.
       reload() is async: parse in onLoaded, not right after reload() */
    FileView {
        id: brightFlag
        path: `${shell.runtimeDir}/vitrina-bright`
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            if (shell.brightSeen) {
                const val = parseInt(brightFlag.text().trim(), 10)
                if (!isNaN(val)) {
                    shell.osdKind = "bright"
                    shell.osdValue = Math.max(0, Math.min(1, val / 100))
                    shell.osdMuted = false
                    shell.osdVisible = true
                    osdTimer.restart()
                }
            }
        }
    }
    property bool hotkeysVisible: false

    /* niri bind toggles this file; inotify-driven, no polling */
    FileView {
        id: hotkeyFlag
        path: `${shell.runtimeDir}/vitrina-hotkeys`
        watchChanges: true
        printErrors: false
        onFileChanged: {
            reload();
            shell.hotkeysVisible = loaded;
        }
        onLoaded: shell.hotkeysVisible = true
        onLoadFailed: shell.hotkeysVisible = false
    }

    Process {
        id: hideHotkeys
        command: ["rm", "-f", `${shell.runtimeDir}/vitrina-hotkeys`]
    }

    /* generated by vitrina.nix from the areas that are actually on, so the
       cheatsheet never lists a bind that does not exist */
    property var hotkeyGroups: []

    FileView {
        id: hotkeysFile
        path: `${Quickshell.env("HOME")}/.config/vitrina/hotkeys.json`
        printErrors: false
        onLoaded: {
            try {
                shell.hotkeyGroups = JSON.parse(text())
            } catch (e) {
                shell.hotkeyGroups = []
            }
        }
        onLoadFailed: shell.hotkeyGroups = []
    }

    Connections {
        target: Wp
        function onSinkVolChanged() {
            shell.osdKind = "volume"
            shell.osdValue = Wp.sinkVol
            shell.osdMuted = Wp.sinkMuted
            shell.osdVisible = true
            osdTimer.restart()
        }
        function onSinkMutedChanged() {
            shell.osdKind = "volume"
            shell.osdValue = Wp.sinkVol
            shell.osdMuted = Wp.sinkMuted
            shell.osdVisible = true
            osdTimer.restart()
        }
        function onSourceMutedChanged() {
            if (shell.osdArmed)
                shell.showToggleOsd(Wp.sourceMuted ? "\uf131" : "\uf130", Wp.sourceMuted ? "Mic Muted" : "Mic On", !Wp.sourceMuted)
        }
    }

    Timer {
        id: osdTimer
        interval: 1600
        onTriggered: shell.osdVisible = false
    }

    /* NetworkManager asks vitrina-agent for any password it is missing */
    function wifiConnect(ssid) {
        wifiAct.running = false
        wifiAct.command = ["nmcli", "device", "wifi", "connect", ssid]
        wifiAct.running = true
    }

    function wifiDisconnect() {
        wifiAct.running = false
        wifiAct.command = ["nmcli", "device", "disconnect", shell.wifiDev]
        wifiAct.running = true
    }

    function btToggleDevice(mac, isConn) {
        btAct.running = false
        btAct.command = ["bluetoothctl", isConn ? "disconnect" : "connect", mac]
        btAct.running = true
    }

    function toggleWifiRadio() {
        wifiCmd.running = false
        wifiCmd.command = ["sh", "-c", "rfkill list wifi | grep -q 'Soft blocked: yes' && rfkill unblock wifi || rfkill block wifi"]
        wifiCmd.running = true
    }

    function toggleBtPower() {
        btCmd.running = false
        btCmd.command = ["sh", "-c", "bluetoothctl show | grep -q 'Powered: yes' && bluetoothctl power off || bluetoothctl power on"]
        btCmd.running = true
    }

    Process {
        id: wifiCmd
        onExited: wifiStatusProc.running = true
    }

    Process {
        id: btCmd
        onExited: btStatusProc.running = true
    }

    Process {
        id: wifiStatusProc
        command: ["sh", "-c", "rfkill list wifi | grep -q 'Soft blocked: yes' && echo off || echo on"]
        stdout: StdioCollector {
            onStreamFinished: shell.wifiOn = this.text.trim() === "on"
        }
    }

    Process {
        id: btStatusProc
        command: ["sh", "-c", "bluetoothctl show | grep -q 'Powered: yes' && echo on || echo off"]
        stdout: StdioCollector {
            onStreamFinished: shell.btOn = this.text.trim() === "on"
        }
    }

    Process {
        id: connStatusProc
        command: ["sh", "-c", "ip route get 1.1.1.1 2>/dev/null | head -1; echo '===TS'; tailscale ip -4 2>/dev/null | head -1"]
        stdout: StdioCollector {
            onStreamFinished: {
                const parts = this.text.split("===TS")
                const m = (parts[0] ?? "").match(/dev\s+(\S+).*src\s+(\S+)/)
                shell.connDev = m ? m[1] : ""
                shell.connAddr = m ? m[2] : ""
                shell.tsIp = (parts[1] ?? "").trim()
            }
        }
    }

    Process {
        id: wifiNetsProc
        command: ["sh", "-c", "[ -n \"$1\" ] || exit 0; nmcli -t -f IN-USE,SIGNAL,SECURITY,SSID device wifi list ifname \"$1\" 2>/dev/null", "sh", shell.wifiDev]
        stdout: StdioCollector {
            onStreamFinished: {
                // one line per access point; the name is last, with \ before
                // any : or \ in it
                const found = new Map()
                for (const line of this.text.split("\n")) {
                    const m = line.match(/^([^:]*):(\d+):([^:]*):(.+)$/)
                    if (!m)
                        continue
                    const ssid = m[4].replace(/\\(.)/g, "$1")
                    const net = {
                        ssid: ssid,
                        secured: m[3] !== "" && m[3] !== "--",
                        strength: parseInt(m[2], 10),
                        signal: "*".repeat(Math.max(1, Math.ceil(m[2] / 25))),
                        connected: m[1] === "*"
                    }
                    const seen = found.get(ssid)
                    if (!seen || net.connected || (!seen.connected && net.strength > seen.strength))
                        found.set(ssid, net)
                }
                const nets = [...found.values()].sort((a, b) => b.connected - a.connected || b.strength - a.strength)
                shell.wifiSsid = nets.length > 0 && nets[0].connected ? nets[0].ssid : ""
                shell.wifiNets = nets
            }
        }
    }

    Process {
        id: btDevicesProc
        command: ["sh", "-c", "echo PAIRED; bluetoothctl devices Paired; echo CONNECTED; bluetoothctl devices Connected; echo BATT; for m in $(bluetoothctl devices Connected | awk '{print $2}'); do p=$(bluetoothctl info \"$m\" 2>/dev/null | sed -n 's/.*Battery Percentage:.*(\\([0-9]*\\)).*/\\1/p' | head -1); [ -n \"$p\" ] && echo \"$m $p\"; done"]
        stdout: StdioCollector {
            onStreamFinished: {
                const paired = {}
                const conn = {}
                const batt = {}
                let mode = ""
                const lines = this.text.split("\n")
                for (let i = 0; i < lines.length; i++) {
                    const line = lines[i].trim()
                    if (line === "PAIRED") {
                        mode = "p"
                        continue
                    }
                    if (line === "CONNECTED") {
                        mode = "c"
                        continue
                    }
                    if (line === "BATT") {
                        mode = "b"
                        continue
                    }
                    if (mode === "b") {
                        const bm = line.match(/^(\S+)\s+(\d+)$/)
                        if (bm)
                            batt[bm[1]] = parseInt(bm[2], 10)
                        continue
                    }
                    const m = line.match(/^Device\s+(\S+)\s+(.*)$/)
                    if (!m)
                        continue
                    if (mode === "p")
                        paired[m[1]] = m[2]
                    else if (mode === "c")
                        conn[m[1]] = true
                }
                const out = []
                for (const mac in paired)
                    out.push({
                        mac: mac,
                        name: paired[mac],
                        connected: conn[mac] === true,
                        battery: batt[mac] !== undefined ? batt[mac] : -1
                    })
                shell.btDevices = out
            }
        }
    }

    Process {
        id: wifiAct
        onExited: {
            wifiNetsProc.running = true
            wifiStatusProc.running = true
        }
    }

    Process {
        id: btAct
        onExited: btDevicesProc.running = true
    }

    Timer {
        id: rfkillDebounce
        interval: 250
        onTriggered: wifiStatusProc.running = true
    }

    Process {
        id: rfkillMonitor
        command: ["rfkill", "event"]
        running: true
        stdout: SplitParser {
            onRead: (line) => {
                if (line.indexOf("type 1") >= 0)
                    rfkillDebounce.restart()
            }
        }
        onExited: rfkillRestart.restart()
    }

    Timer {
        id: rfkillRestart
        interval: 2000
        onTriggered: rfkillMonitor.running = true
    }

    Process {
        id: btMonitor
        command: ["dbus-monitor", "--system", "type='signal',interface='org.freedesktop.DBus.Properties',path='/org/bluez/hci0'"]
        running: true
        stdout: SplitParser {
            onRead: (line) => {
                if (line.indexOf("Powered") >= 0)
                    btStatusProc.running = true
            }
        }
        onExited: btRestart.restart()
    }

    Timer {
        id: btRestart
        interval: 2000
        onTriggered: btMonitor.running = true
    }

    Timer {
        id: linkDebounce
        interval: 250
        onTriggered: connStatusProc.running = true
    }

    Process {
        id: linkMonitor
        command: ["ip", "monitor", "link"]
        running: true
        stdout: SplitParser {
            onRead: (line) => {
                if (line.trim().length > 0)
                    linkDebounce.restart()
            }
        }
        onExited: linkRestart.restart()
    }

    Timer {
        id: linkRestart
        interval: 2000
        onTriggered: linkMonitor.running = true
    }

    Component.onCompleted: {
        shell.brightSeen = true
        recordStatusProc.running = true
        wifiStatusProc.running = true
        btStatusProc.running = true
        connStatusProc.running = true
        wifiNetsProc.running = true
        btDevicesProc.running = true
    }

    Variants {
        model: Quickshell.screens.filter(s => s === shell.mainScreen)

        PanelWindow {
            id: island
            Binding { target: Bar; property: "pillWidth"; value: headRow.width + 28 }
            required property var modelData
            screen: modelData
            anchors {
                top: true
                left: true
                right: true
            }
            /* resizing a layer surface every frame stutters, so it only has two
               sizes: tall enough for a toast, or the whole screen until a
               panel has finished closing. the mask keeps the rest click-through */
            implicitHeight: (island.menuOpen || closeSettle.running) ? modelData.height : 300
            /* ignore other layers' exclusive zones, the bar's own reservation
               among them */
            exclusiveZone: -1
            color: "transparent"
            readonly property bool menuOpen: island.expanded || island.powerOpen || island.trayOpen
            onMenuOpenChanged: if (!menuOpen) closeSettle.restart()

            Timer {
                id: closeSettle
                interval: Motion.panel + 60
            }

            WlrLayershell.keyboardFocus: island.menuOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
            mask: Region {
                /* Leave the gaps between floating pills click-through. */
                Region { item: strip }
                item: (island.powerOpen || island.trayOpen || island.expanded) ? outsideCatcher : morph
                Region { item: workspaceBg }
                Region { item: battery }
                Region {
                    item: powerPill
                }
                Region {
                    item: trayPill
                }
            }

            MouseArea {
                id: outsideCatcher
                anchors.fill: parent
                enabled: island.menuOpen
                onClicked: {
                    island.closeOverlays()
                    shell.closeLauncher()
                }

                Shortcut {
                    sequence: "Escape"
                    enabled: island.menuOpen
                    onActivated: island.closeOverlays()
                }
            }

            function closeOverlays() {
                island.powerOpen = false
                island.trayMenuHandle = null
                island.trayMenuStack = []
                island.trayOpen = false
                island.expanded = false
            }

            SystemClock {
                id: clk
                precision: SystemClock.Minutes
            }

            property bool expanded: false
            onExpandedChanged: {
                shell.islandExpanded = expanded
                if (expanded) {
                    shell.markRead()
                    shell.flashNotif = null
                    shell.notifHovering = false
                    shell.stopNotifCountdown()
                } else {
                    shell.closeLauncher()
                }
            }
            Component.onCompleted: shell.islandWindow = island
            Component.onDestruction: {
                if (shell.islandWindow === island)
                    shell.islandWindow = null
            }
            property bool outOpen: false
            property bool inOpen: false
            property bool appsOpen: false
            property bool powerOpen: false
            property bool trayOpen: false
            property var expandedNotifGroups: ({})
            property var shownNotifs: ({}) // ids that already slid in, never read by a binding

            function isGroupExpanded(key) {
                return Boolean(expandedNotifGroups[key])
            }

            function toggleGroupExpanded(key) {
                const next = Object.assign({}, expandedNotifGroups)
                next[key] = !next[key]
                expandedNotifGroups = next
            }

            readonly property var notifDisplayItems: {
                const list = ns.trackedNotifications.values
                const groups = []
                const byKey = {}
                for (let i = 0; i < list.length; i++) {
                    const n = list[i]
                    const key = (n && n.appName && n.appName.length > 0) ? n.appName : "Notifications"
                    if (!byKey[key]) {
                        byKey[key] = { key: key, items: [] }
                        groups.push(byKey[key])
                    }
                    byKey[key].items.push(n)
                }
                const out = []
                for (let g = 0; g < groups.length; g++) {
                    const grp = groups[g]
                    const expanded = Boolean(expandedNotifGroups[grp.key])
                    if (grp.items.length === 1 || !expanded) {
                        out.push({
                            notif: grp.items[0],
                            groupKey: grp.key,
                            groupItems: grp.items,
                            stackCount: grp.items.length,
                            isGroupHead: grp.items.length > 1,
                            isExpandedHead: false
                        })
                    } else {
                        for (let j = 0; j < grp.items.length; j++) {
                            out.push({
                                notif: grp.items[j],
                                groupKey: grp.key,
                                groupItems: grp.items,
                                stackCount: grp.items.length,
                                isGroupHead: false,
                                isExpandedHead: j === 0
                            })
                        }
                    }
                }
                return out
            }

            property string tab: "music"
            readonly property int tabIndex: tab === "calendar" ? 2 : (tab === "settings" ? 1 : 0)
            readonly property int panelMaxH: Math.min(690, modelData.height - 80)
            property var trayMenuHandle: null
            property string trayMenuTitle: ""
            property var trayMenuStack: []

            function trayMenuOpen(item) {
                trayMenuStack = []
                trayMenuHandle = item.menu
                trayMenuTitle = item.title.length > 0 ? item.title : item.id
            }

            function trayMenuDrill(entry) {
                trayMenuStack = trayMenuStack.concat([{
                    menu: trayMenuHandle,
                    title: trayMenuTitle
                }])
                trayMenuHandle = entry
                trayMenuTitle = entry.text
            }

            function trayMenuBack() {
                if (trayMenuStack.length === 0) {
                    trayMenuHandle = null
                    trayMenuTitle = ""
                    return
                }
                const s = trayMenuStack[trayMenuStack.length - 1]
                trayMenuStack = trayMenuStack.slice(0, trayMenuStack.length - 1)
                trayMenuHandle = s.menu
                trayMenuTitle = s.title
            }

            function trayClose() {
                trayOpen = false
                trayMenuHandle = null
                trayMenuStack = []
            }
            property string connView: ""
            property var players: shell.players
            property int playerIndex: 0
            property bool shuffleOn: false
            property int loopState: 0
            readonly property var activePlayer: shell.activePlayer
            readonly property var currentPlayer: players.length > 0 ? players[Math.min(playerIndex, players.length - 1)] : null

            function toggleShuffle(name) {
                shuffleOn = !shuffleOn
                pc(["shuffle", shuffleOn ? "On" : "Off"], name)
            }

            function cycleLoop(name) {
                loopState = (loopState + 1) % 3
                pc(["loop", ["None", "Track", "Playlist"][loopState]], name)
            }

            function nextPlayer() {
                if (players.length > 0)
                    playerIndex = (playerIndex + 1) % players.length
            }

            function prevPlayer() {
                if (players.length > 0)
                    playerIndex = (playerIndex - 1 + players.length) % players.length
            }

            function fmtTime(sec) {
                const s = Math.max(0, Math.floor(sec || 0))
                const m = Math.floor(s / 60)
                const r = s % 60
                return m + ":" + (r < 10 ? "0" + r : r)
            }
            property bool hasPlayer: shell.hasPlayer
            property bool isPlaying: shell.isPlaying
            property bool hasUnread: shell.hasUnread
            /* a playing song takes the clock's place in the pill */
            readonly property bool songShown: hasPlayer && isPlaying && (shell.trackName.length > 0 || shell.lyricLine.length > 0)

            function toggleExpand() {
                expanded = !expanded
                powerOpen = false
                if (expanded) {
                    playerIndex = 0
                    wifiNetsProc.running = true
                    btDevicesProc.running = true
                    connStatusProc.running = true
                }
            }

            function clearAll() {
                for (let i = 0; i < notifRepeater.count; i++) {
                    const it = notifRepeater.itemAt(i)
                    if (it)
                        it.vanish(i * 35)
                }
            }

            function pc(args, player) {
                shell.pc(args, player)
            }

            function seek(player, sec) {
                shell.seek(player, sec)
            }

        RectangularShadow {
            anchors.fill: morph
            radius: morph.radius
            offset.y: 10
            blur: 44
            color: "#80000000"
            opacity: morph.open ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: Motion.fade }
            }
        }

            /* the bar is the top of a frame around the screen. panels grow out
               of it, so they share its colour and need no edge of their own */
            Rectangle {
                id: strip
                width: parent.width
                height: shell.floatingBar ? 0 : Colors.barHeight
                color: Colors.bg
            }

            function panelJoin(panel) {
                return shell.floatingBar ? 0 : Math.max(0, Math.min(Colors.panelRadius, panel.height - Colors.barHeight))
            }

            Fillet {
                atLeft: true
                y: shell.floatingBar ? 0 : Colors.barHeight
                size: Colors.frameRadius
            }

            Fillet {
                x: parent.width - size
                y: shell.floatingBar ? 0 : Colors.barHeight
                size: Colors.frameRadius
            }

            Fillet {
                anchors.right: morph.left
                y: Colors.barHeight
                size: island.panelJoin(morph)
            }

            Fillet {
                atLeft: true
                anchors.left: morph.right
                y: Colors.barHeight
                size: island.panelJoin(morph)
            }

            Fillet {
                anchors.right: trayPill.left
                y: Colors.barHeight
                size: island.panelJoin(trayPill)
            }

            Fillet {
                atLeft: true
                anchors.left: trayPill.right
                y: Colors.barHeight
                size: island.panelJoin(trayPill)
            }

            Fillet {
                anchors.right: powerPill.left
                y: Colors.barHeight
                size: island.panelJoin(powerPill)
            }

            /* the power menu also touches the right side of the frame */
            Fillet {
                anchors.right: powerPill.right
                anchors.top: powerPill.bottom
                size: island.panelJoin(powerPill)
            }

        Rectangle {
                        id: morph
                        anchors.top: parent.top
                        anchors.topMargin: shell.barInset
                        anchors.horizontalCenter: parent.horizontalCenter
                        property bool miniPlayerOpen: false
                        readonly property bool notifExpanded: notifRow.active && notifHoverHandler.hovered
                        readonly property bool miniActive: miniPlayerOpen && !island.expanded && !notifRow.active && island.hasPlayer
                        readonly property bool open: island.expanded
                        readonly property bool miniLyrics: miniActive && shell.lyrics.length > 0
                        width: island.expanded ? 740 : (morph.notifExpanded ? 380 : (morph.miniActive ? Math.max(morph.miniLyrics ? 580 : 344, headRow.width + 28) : (notifRow.active ? notifRow.width + 28 : headRow.width + 28)))
                        height: island.expanded ? Math.min(cols.implicitHeight + cols.y + 20, island.panelMaxH) : (morph.notifExpanded ? Math.min(notifExpandedCard.implicitHeight + 24, 240) : (morph.miniActive ? Colors.barHeight + miniPlayerCard.height + 12 : Colors.barHeight))
                        radius: (morph.open || morph.notifExpanded || morph.miniActive) ? Colors.panelRadius : Colors.barHeight / 2
                        topLeftRadius: shell.floatingBar ? radius : 0
                        topRightRadius: shell.floatingBar ? radius : 0
                color: Colors.bg
                        border.width: 1
                        border.color: Colors.hairline
                        clip: true

            HoverHandler {
                id: morphMenuHover
                enabled: morph.open
                onHoveredChanged: {
                    if (hovered)
                        morphLeaveTimer.stop()
                    else if (morph.open)
                        morphLeaveTimer.restart()
                }
            }

            Timer {
                id: morphLeaveTimer
                interval: 350
                onTriggered: {
                    if (!morphMenuHover.hovered && morph.open && !scratchEdit.activeFocus)
                        island.expanded = false
                }
            }

            HoverHandler {
                id: notifHoverHandler
                enabled: notifRow.active
                onHoveredChanged: shell.notifHovering = hovered && notifRow.active
            }

            HoverHandler {
                id: pillHoverHandler
                enabled: !island.expanded && !notifRow.active && island.hasPlayer
                onHoveredChanged: {
                    if (hovered) {
                        miniHoverDelay.restart()
                    } else {
                        miniHoverDelay.stop()
                        morph.miniPlayerOpen = false
                    }
                }
            }

            Timer {
                id: miniHoverDelay
                interval: 220
                onTriggered: {
                    if (pillHoverHandler.hovered && !island.expanded && !notifRow.active && island.hasPlayer)
                        morph.miniPlayerOpen = true
                }
            }



            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
            }

            Behavior on width {
                NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: morph.open ? Motion.swell : Motion.glide }
            }

            Behavior on height {
                NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: morph.open ? Motion.swell : Motion.glide }
            }

            Behavior on radius {
                NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: morph.open ? Motion.swell : Motion.glide }
            }

                Rectangle {
                    x: (morph.width - width) / 2
                    y: 3
                    width: headRow.width + 28
                    height: Colors.barHeight - 6
                    radius: height / 2
                    color: Colors.card
                    opacity: headHit.containsMouse && !morph.open && !notifRow.active ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: Motion.quick } }
                }

            Row {
                id: headRow
                x: (morph.width - headRow.width) / 2
                y: 0
                height: Colors.barHeight
                spacing: 8
                opacity: notifRow.active || island.expanded ? 0 : 1
                visible: opacity > 0.01

                Behavior on opacity {
                    NumberAnimation { duration: Motion.fade }
                }

                ClippingRectangle {
                    visible: island.activePlayer !== null && island.activePlayer.art.length > 0 && !island.expanded
                    width: 16
                    height: 16
                    radius: 4
                    anchors.verticalCenter: parent.verticalCenter
                    color: Colors.cardHover

                    Image {
                        anchors.fill: parent
                        source: island.activePlayer ? island.activePlayer.art : ""
                        sourceSize: Qt.size(32, 32)
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                    }
                }


                Text {
                    id: trackTitleText
                    visible: island.hasPlayer && !lyricArea.visible && text.length > 0
                    width: Math.min(implicitWidth, 220)
                    height: parent.height
                    verticalAlignment: Text.AlignVCenter
                    elide: Text.ElideRight
                    text: shell.trackName
                    textFormat: Text.PlainText
                    color: island.isPlaying ? Colors.fg : Colors.muted
                    font.pixelSize: 13
                    font.family: Look.boldFont
                    font.weight: Font.Bold

                    Behavior on color {
                        ColorAnimation { duration: Motion.quick }
                    }
                }

                Item {
                    id: lyricArea
                    anchors.verticalCenter: parent.verticalCenter
                    /* synced lyric for the chosen player; absent entirely (no
                       reserved space) when no line is live */
                    readonly property real overflow: Math.max(0, lyricText.implicitWidth - width)
                    property real scrollMs: 0
                    visible: lyricText.text.length > 0
                    width: Math.min(lyricText.implicitWidth, 520)
                    height: parent.height
                    clip: true

                    onOverflowChanged: {
                        if (overflow <= 0)
                            lyricText.x = 0
                    }

                    function showLine() {
                        lyricText.x = 0
                        scrollMs = computeScrollMs()
                        lyricScroll.restart()
                        if (lyricText.text.length > 0)
                            lyricEnter.restart()
                    }

                    function computeScrollMs() {
                        if (overflow <= 0)
                            return 0
                        /* time the marquee to the current line: finish shortly
                           before the next line swaps in */
                        const rem = shell.lyricRemaining()
                        if (rem > 0)
                            return Math.max(300, Math.min(rem * 1000, 8000))
                        /* last line has no deadline — use a readable pace */
                        return Math.max(1200, Math.min(overflow * 30, 8000))
                    }

                    Text {
                        id: lyricText
                        y: 0
                        height: lyricArea.height
                        verticalAlignment: Text.AlignVCenter
                        text: shell.lyricLine
                        textFormat: Text.PlainText
                        /* with word timing the two halves below draw the line
                           instead, and this only sizes it */
                        color: shell.lyricSung !== null ? "transparent" : Colors.alpha(Colors.accent, "d9")
                        font.pixelSize: 14
                        font.family: Look.boldFont
                        font.weight: Font.Bold

                        TextMetrics {
                            id: sungMetrics
                            font: lyricText.font
                            text: shell.lyricSung ?? ""
                        }

                        /* the same text clipped on each side of the split, so
                           both stay glyph for glyph in place. never one over
                           the other: the edges underneath show as a rim */
                        Item {
                            id: sungPart
                            width: Math.round(sungMetrics.advanceWidth)
                            height: parent.height
                            visible: shell.lyricSung !== null
                            clip: true

                            Behavior on width {
                                NumberAnimation { duration: Motion.quick }
                            }

                            Text {
                                height: parent.height
                                verticalAlignment: Text.AlignVCenter
                                text: lyricText.text
                                textFormat: Text.PlainText
                                color: Colors.accent
                                font: lyricText.font
                            }
                        }

                        Item {
                            x: sungPart.width
                            width: Math.max(0, lyricText.width - x)
                            height: parent.height
                            visible: sungPart.visible
                            clip: true

                            Text {
                                x: -parent.x
                                height: parent.height
                                verticalAlignment: Text.AlignVCenter
                                text: lyricText.text
                                textFormat: Text.PlainText
                                color: Colors.fg
                                font: lyricText.font
                            }
                        }
                    }

                    /* restart per line (not per text value) so a repeated
                       identical line still scrolls from the start; callLater
                       lets implicitWidth settle before measuring the overflow */
                    Connections {
                        target: shell
                        function onLyricIndexChanged() {
                            Qt.callLater(lyricArea.showLine)
                        }
                        function onIsPlayingChanged() {
                            Qt.callLater(lyricArea.showLine)
                        }
                    }

                    /* scroll a line that does not fit, timed to arrive at the
                       end just before the next line appears; it stays there
                       until the index changes and resets it */
                    NumberAnimation {
                        id: lyricScroll
                        target: lyricText
                        property: "x"
                        from: 0
                        to: -lyricArea.overflow
                        duration: lyricArea.scrollMs
                        easing.type: Easing.Linear
                    }

                    /* new line rises into place from below instead of popping */
                    ParallelAnimation {
                        id: lyricEnter

                        NumberAnimation {
                            target: lyricText
                            property: "y"
                            from: lyricArea.height * 0.7
                            to: 0
                            duration: 240
                            easing.type: Easing.OutCubic
                        }

                        NumberAnimation {
                            target: lyricText
                            property: "opacity"
                            from: 0
                            to: 1
                            duration: 200
                            easing.type: Easing.OutCubic
                        }
                    }
                }

                Rectangle {
                    visible: !island.songShown && ((island.activePlayer !== null && island.activePlayer.art.length > 0 && !island.expanded) || trackTitleText.visible || lyricArea.visible)
                    width: 1
                    height: 11
                    radius: 0.5
                    color: Colors.alpha(Colors.fg, "26")
                    anchors.verticalCenter: parent.verticalCenter
                }

                /* a digit each, so a new minute rolls in. While a notification
                   is unread a ripple keeps crossing them */
                Row {
                    id: clockText
                    readonly property string time: Qt.formatDateTime(clk.date, "HH:mm")
                    readonly property bool unread: island.hasUnread && !island.expanded
                    signal ripple()
                    signal settle()
                    visible: !island.songShown
                    height: parent.height
                    onUnreadChanged: if (!unread) settle()

                    Timer {
                        interval: 3000
                        repeat: true
                        triggeredOnStart: true
                        running: clockText.unread
                        onTriggered: clockText.ripple()
                    }

                    Repeater {
                        model: 5

                        Item {
                            id: clockDigit
                            required property int index
                            readonly property string value: clockText.time.charAt(index)
                            property real lit: 0
                            width: digitText.implicitWidth
                            height: parent.height
                            onValueChanged: if (Motion.idle) roll.restart()

                            Text {
                                id: digitText
                                text: clockDigit.value
                                color: Qt.tint(Colors.fg, Qt.alpha(Colors.accent, clockDigit.lit))
                                font.pixelSize: 15
                                font.family: Look.boldFont
                                font.weight: Font.Black
                                height: parent.height
                                verticalAlignment: Text.AlignVCenter
                            }

                            ParallelAnimation {
                                id: roll
                                NumberAnimation { target: digitText; property: "y"; from: 9; to: 0; duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop }
                                NumberAnimation { target: digitText; property: "opacity"; from: 0; to: 1; duration: Motion.fade }
                            }

                            SequentialAnimation {
                                id: ripple
                                // one digit behind the other
                                PauseAnimation { duration: clockDigit.index * 80 }
                                ParallelAnimation {
                                    NumberAnimation { target: digitText; property: "y"; to: Motion.calm ? 0 : -3; duration: 180; easing.type: Easing.OutQuad }
                                    NumberAnimation { target: clockDigit; property: "lit"; to: 1; duration: 180 }
                                }
                                ParallelAnimation {
                                    NumberAnimation { target: digitText; property: "y"; to: 0; duration: 340; easing.type: Easing.OutBack }
                                    NumberAnimation { target: clockDigit; property: "lit"; to: 0; duration: 500 }
                                }
                            }

                            Connections {
                                target: clockText
                                function onRipple() { ripple.restart() }
                                function onSettle() {
                                    ripple.stop()
                                    digitText.y = 0
                                    clockDigit.lit = 0
                                }
                            }
                        }
                    }
                }

                Text {
                    id: dateText
                    text: Qt.formatDateTime(clk.date, "ddd d")
                    visible: !island.songShown
                    color: Colors.muted
                    font.pixelSize: 13
                    font.family: Look.boldFont
                    font.weight: Font.Bold
                    height: parent.height
                    verticalAlignment: Text.AlignVCenter
                }

                /* stands in for the clock's unread ripple while a song hides it */
                Rectangle {
                    visible: island.songShown && clockText.unread
                    width: 7
                    height: 7
                    radius: 3.5
                    color: Colors.accent
                    anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                    text: "\uf130"
                    font.family: "Maple Mono NF"
                    font.pixelSize: 14
                    color: Colors.danger
                    height: parent.height
                    verticalAlignment: Text.AlignVCenter
                    visible: shell.micInUse
                    scale: visible ? 1 : 0

                    Behavior on scale {
                        NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop }
                    }
                }

                Text {
                    text: "\uf03d"
                    font.family: "Maple Mono NF"
                    font.pixelSize: 14
                    color: Colors.danger
                    height: parent.height
                    verticalAlignment: Text.AlignVCenter
                    visible: shell.camInUse
                    scale: visible ? 1 : 0

                    Behavior on scale {
                        NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop }
                    }
                }

                Text {
                    text: "\uf1f6"
                    font.family: "Maple Mono NF"
                    font.pixelSize: 14
                    color: Colors.muted
                    height: parent.height
                    verticalAlignment: Text.AlignVCenter
                    visible: shell.dnd
                    scale: visible ? 1 : 0

                    Behavior on scale {
                        NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop }
                    }
                }

                Text {
                    text: "\uf0f4"
                    font.family: "Maple Mono NF"
                    font.pixelSize: 14
                    color: Colors.accent
                    height: parent.height
                    verticalAlignment: Text.AlignVCenter
                    visible: shell.caffeine
                    scale: visible ? 1 : 0

                    Behavior on scale {
                        NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop }
                    }
                }

                Row {
                    id: timerPillIndicator
                    visible: shell.timerRemaining > 0
                    height: parent.height
                    spacing: 4

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "\uf252"
                        font.family: "Maple Mono NF"
                        font.pixelSize: 12
                        color: shell.timerRunning ? Colors.accent : Colors.muted
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: shell.fmtDuration(shell.timerRemaining)
                        font.family: "Maple Mono NF"
                        font.pixelSize: 14
                        font.weight: Font.Bold
                        color: shell.timerRunning ? Colors.accent : Colors.muted
                    }
                }

                Rectangle {
                    id: recDotIndicator
                    width: 7
                    height: 7
                    radius: 3.5
                    color: Colors.danger
                    anchors.verticalCenter: parent.verticalCenter
                    visible: shell.recording
                    scale: visible ? 1 : 0

                    Behavior on scale {
                        NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop }
                    }
                }
            }

                Row {
                    id: notifRow
                    readonly property bool active: shell.flashNotif !== null && !island.expanded
                    onActiveChanged: {
                        if (!active)
                            shell.notifHovering = false
                    }
                    x: 12
                    y: 0
                    height: Colors.barHeight
                    spacing: 8
                    opacity: active && !morph.notifExpanded ? 1 : 0
                    visible: opacity > 0.01
                    Behavior on opacity {
                        NumberAnimation { duration: Motion.fade }
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "\uf0f3"
                        font.family: "Maple Mono NF"
                        font.pixelSize: 15
                        color: Colors.accent
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(implicitWidth, 240)
                        elide: Text.ElideRight
                        text: shell.flashNotif ? shell.flashNotif.summary : ""
                        font.pixelSize: 14
                        font.family: Look.boldFont
                        font.weight: Font.Bold
                        color: Colors.fg
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: text.length > 0
                        width: Math.min(implicitWidth, 260)
                        elide: Text.ElideRight
                        text: shell.flashNotif && shell.flashNotif.body ? shell.flashNotif.body.replace(/\n/g, " ") : ""
                        font.pixelSize: 14
                        color: Colors.muted
                    }
                }

                Column {
                    id: notifExpandedCard
                    readonly property var extraActions: shell.flashNotif ? shell.flashNotif.actions.filter(a => a.identifier !== "default") : []
                    readonly property string resolvedIcon: shell.resolveNotifIcon(shell.flashNotif)
                    x: 14
                    y: 12
                    width: 380 - 28
                    spacing: 5
                    z: 2
                    opacity: morph.notifExpanded ? 1 : 0
                    visible: opacity > 0.01

                    Behavior on opacity {
                        NumberAnimation { duration: Motion.fade }
                    }

                    Item {
                        width: parent.width
                        height: 16

                        Row {
                            anchors.left: parent.left
                            anchors.right: toastCloseBtn.left
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 7

                            IconImage {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 14
                                height: 14
                                implicitSize: 14
                                visible: notifExpandedCard.resolvedIcon.length > 0
                                source: notifExpandedCard.resolvedIcon
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: notifExpandedCard.resolvedIcon.length === 0
                                text: "\uf0f3"
                                font.family: "Maple Mono NF"
                                font.pixelSize: 14
                                color: shell.flashNotif && shell.flashNotif.urgency === 2 ? Colors.danger : Colors.accent
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 22
                                elide: Text.ElideRight
                                text: shell.flashNotif && shell.flashNotif.appName ? shell.flashNotif.appName : "Notification"
                                font.pixelSize: 12
                                font.family: Look.boldFont
                                font.weight: Font.Bold
                                color: shell.flashNotif && shell.flashNotif.urgency === 2 ? Colors.danger : Colors.accent
                            }
                        }

                        Text {
                            id: toastCloseBtn
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            text: "\uf00d"
                            font.family: "Maple Mono NF"
                            font.pixelSize: 12
                            color: toastCloseHover.containsMouse ? Colors.fg : Colors.muted

                            Behavior on color {
                                ColorAnimation { duration: Motion.quick }
                            }

                            MouseArea {
                                id: toastCloseHover
                                anchors.fill: parent
                                anchors.margins: -5
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    shell.markRead(shell.flashNotif)
                                    shell.flashNotif = null
                                    shell.notifHovering = false
                                    shell.stopNotifCountdown()
                                }
                            }
                        }
                    }

                    Text {
                        width: parent.width
                        text: shell.flashNotif ? shell.flashNotif.summary : ""
                        font.pixelSize: 14
                        font.family: Look.boldFont
                        font.weight: Font.Bold
                        color: Colors.fg
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                    }

                    Text {
                        width: parent.width
                        visible: text.length > 0
                        text: shell.flashNotif && shell.flashNotif.body ? shell.flashNotif.body : ""
                        font.pixelSize: 14
                        lineHeight: 1.2
                        color: Colors.muted
                        wrapMode: Text.Wrap
                        maximumLineCount: 7
                        elide: Text.ElideRight
                    }

                    Row {
                        visible: notifExpandedCard.extraActions.length > 0
                        width: parent.width
                        topPadding: 3
                        spacing: 6

                        Repeater {
                            model: notifExpandedCard.extraActions

                            delegate: Rectangle {
                                required property var modelData
                                width: toastActionLabel.implicitWidth + 16
                                height: 22
                                radius: Colors.controlRadius
                                color: toastActionHover.containsMouse ? Colors.cardHover : Colors.card
                                border.width: 1
                                border.color: Colors.hairline

                                Behavior on color {
                                    ColorAnimation { duration: Motion.quick }
                                }

                                Text {
                                    id: toastActionLabel
                                    anchors.centerIn: parent
                                    text: modelData.text
                                    color: toastActionHover.containsMouse ? Colors.accent : Colors.fg
                                    font.pixelSize: 12
                                }

                                MouseArea {
                                    id: toastActionHover
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        shell.markRead(shell.flashNotif)
                                        modelData.invoke()
                                        shell.flashNotif = null
                                        shell.notifHovering = false
                                        shell.stopNotifCountdown()
                                    }
                                }
                            }
                        }
                    }
                }

                Rectangle {
                    id: notifProgressBar
                    visible: notifRow.active
                    x: morph.radius
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 1
                    height: 2
                    radius: 1
                    width: Math.max(0, (morph.width - morph.radius * 2) * shell.notifProgress)
                    color: shell.flashNotif && shell.flashNotif.urgency === 2 ? Colors.alpha(Colors.danger, "cc") : Colors.alpha(Colors.accent, "aa")
                    z: 3
                }

                MouseArea {
                    /* clicking the toast runs the notification's default action;
                       action-less notifications still open the island. Right-click
                       dismisses the preview immediately. */
                    x: 0
                    y: 0
                    width: morph.width
                    height: morph.height
                    enabled: notifRow.active
                    visible: notifRow.active
                    z: 1
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    onClicked: (mouse) => {
                        if (mouse.button === Qt.RightButton) {
                            shell.markRead(shell.flashNotif)
                            shell.flashNotif = null
                            shell.notifHovering = false
                            shell.stopNotifCountdown()
                            return
                        }
                        const clicked = shell.flashNotif
                        if (shell.handleNotificationClick(clicked)) {
                            shell.markRead(clicked)
                            shell.flashNotif = null
                            shell.notifHovering = false
                            shell.stopNotifCountdown()
                        } else {
                            island.toggleExpand()
                        }
                    }
                }

                Item {
                    id: miniPlayerCard
                    x: 12
                    y: Colors.barHeight
                    width: morph.width - 24
                    height: morph.miniLyrics ? 44 + 10 + miniLyricsView.height : 44
                    z: 2
                    opacity: morph.miniActive ? 1 : 0
                    visible: opacity > 0.01

                    Behavior on opacity {
                        NumberAnimation { duration: Motion.fade }
                    }

                    Rectangle {
                        x: 0
                        y: -4
                        width: parent.width
                        height: 1
                        color: Colors.hairline
                    }

                    /* clicking anywhere on the mini-player background opens the full island */
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            morph.miniPlayerOpen = false
                            island.tab = "music"
                            island.toggleExpand()
                        }
                    }

                    LyricsView {
                        id: miniLyricsView
                        y: 54
                        width: parent.width
                        height: implicitHeight
                        visible: shell.lyrics.length > 0
                        lines: shell.lyrics
                        synced: shell.lyricsSynced
                        currentLine: shell.lyricIndex
                        lyricPos: shell.lyricPos
                    }

                    ClippingRectangle {
                        id: miniArt
                        width: 40
                        height: 40
                        radius: Colors.controlRadius
                        color: Colors.cardHover
                        anchors.left: parent.left
                        y: 2

                        Image {
                            anchors.fill: parent
                            source: island.activePlayer ? island.activePlayer.art : ""
                            sourceSize: Qt.size(80, 80)
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            visible: status === Image.Ready
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: !island.activePlayer || island.activePlayer.art.length === 0
                            text: "\uf001"
                            font.family: "Maple Mono NF"
                            font.pixelSize: 18
                            color: Colors.accent
                        }
                    }

                    Column {
                        anchors.left: miniArt.right
                        anchors.leftMargin: 10
                        anchors.right: miniCtls.left
                        anchors.rightMargin: 10
                        anchors.verticalCenter: miniArt.verticalCenter
                        spacing: 2

                        Text {
                            width: parent.width
                            text: island.activePlayer ? island.activePlayer.title : ""
                            color: Colors.fg
                            font.pixelSize: 14
                            font.family: Look.boldFont
                            font.weight: Font.Bold
                            elide: Text.ElideRight
                        }

                        Text {
                            width: parent.width
                            text: island.activePlayer ? island.activePlayer.artist : ""
                            color: Colors.muted
                            font.pixelSize: 12
                            elide: Text.ElideRight
                        }
                    }

                    Row {
                        id: miniCtls
                        anchors.right: parent.right
                        anchors.verticalCenter: miniArt.verticalCenter
                        spacing: 10

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "\uf048"
                            font.family: "Maple Mono NF"
                            font.pixelSize: 15
                            color: miniPrevHover.containsMouse ? Colors.accent : Colors.fg

                            MouseArea {
                                id: miniPrevHover
                                anchors.fill: parent
                                anchors.margins: -5
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: island.pc(["previous"], island.activePlayer ? island.activePlayer.name : "")
                            }
                        }

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 30
                            height: 30
                            radius: island.isPlaying ? Colors.controlRadius : 15
                            color: miniPlayHover.containsMouse ? Colors.alpha(Colors.accent, "d9") : Colors.accent

                            Behavior on radius {
                                NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop }
                            }

                            Text {
                                anchors.centerIn: parent
                                leftPadding: island.isPlaying ? 0 : 1
                                text: island.isPlaying ? "\uf04c" : "\uf04b"
                                font.family: "Maple Mono NF"
                                font.pixelSize: 14
                                color: Colors.bg
                            }

                            MouseArea {
                                id: miniPlayHover
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: island.pc(["play-pause"], island.activePlayer ? island.activePlayer.name : "")
                            }
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "\uf051"
                            font.family: "Maple Mono NF"
                            font.pixelSize: 15
                            color: miniNextHover.containsMouse ? Colors.accent : Colors.fg

                            MouseArea {
                                id: miniNextHover
                                anchors.fill: parent
                                anchors.margins: -5
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: island.pc(["next"], island.activePlayer ? island.activePlayer.name : "")
                            }
                        }
                    }
                }

            MouseArea {
                id: headHit
                x: island.expanded ? hero.x : (morph.width - (headRow.width + 28)) / 2
                y: island.expanded ? hero.y : 0
                width: island.expanded ? hero.width : headRow.width + 28
                height: island.expanded ? hero.height : Colors.barHeight
                enabled: !notifRow.active
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                cursorShape: Qt.PointingHandCursor
                onClicked: (mouse) => {
                    if (mouse.button === Qt.MiddleButton) {
                        island.pc(["play-pause"], island.activePlayer ? island.activePlayer.name : "")
                        return
                    }
                    if (shell.timerRemaining > 0) {
                        const tp = timerPillIndicator.mapFromItem(headHit, mouse.x, mouse.y)
                        const onTimer = tp.x >= -4 && tp.x <= timerPillIndicator.width + 4 && tp.y >= 0 && tp.y <= headHit.height
                        if (onTimer) {
                            if (mouse.button === Qt.RightButton) {
                                shell.cancelTimer()
                            } else {
                                island.tab = "settings"
                                island.connView = "timer"
                                if (!island.expanded)
                                    island.toggleExpand()
                            }
                            return
                        }
                    }
                    if (shell.recording) {
                        const rp = recDotIndicator.mapFromItem(headHit, mouse.x, mouse.y)
                        const onRec = rp.x >= -5 && rp.x <= recDotIndicator.width + 5 && rp.y >= -5 && rp.y <= recDotIndicator.height + 5
                        if (onRec) {
                            if (mouse.button === Qt.RightButton) {
                                shell.record("stop")
                            } else {
                                island.tab = "settings"
                                island.connView = "recording"
                                if (!island.expanded)
                                    island.toggleExpand()
                            }
                            return
                        }
                    }
                    if (mouse.button === Qt.RightButton)
                        return
                    island.toggleExpand()
                }

                WheelHandler {
                    enabled: !island.expanded && !notifRow.active
                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                    // in percents, a whole notch being five of them. a high
                    // resolution wheel reports small parts of a notch
                    property real turned: 0

                    onWheel: (event) => {
                        turned += event.angleDelta.y
                        const percents = Math.trunc(turned / 24)
                        turned -= percents * 24
                        if (percents !== 0)
                            Wp.setSinkVolume(Wp.sinkVol + percents / 100)
                        event.accepted = true
                    }
                }
            }

            /* what the pill grows into: the time, large, and the day */
            Row {
                id: hero
                x: 24
                y: 14
                spacing: 16
                opacity: island.expanded ? 1 : 0
                visible: opacity > 0.01
                transform: Translate {
                    x: island.expanded ? 0 : 40
                    Behavior on x { NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.swell } }
                }

                Behavior on opacity { NumberAnimation { duration: Motion.fade } }

                Text {
                    text: Qt.formatDateTime(clk.date, "HH:mm")
                    color: Colors.accent
                    font.pixelSize: 46
                    font.family: Look.boldFont
                    font.weight: Font.Black
                    font.letterSpacing: -1
                }

                Column {
                    anchors.verticalCenter: parent.verticalCenter

                    Text {
                        text: Qt.formatDateTime(clk.date, "dddd")
                        color: Colors.fg
                        font.pixelSize: 18
                        font.family: Look.boldFont
                        font.weight: Font.ExtraBold
                    }

                    Text {
                        text: Qt.formatDateTime(clk.date, "d MMMM") + (calCard.weatherLoaded ? "  \u00b7  " + calCard.weatherTemp + " " + calCard.weatherDesc.toLowerCase() : "")
                        color: Colors.muted
                        font.pixelSize: 14
                        font.family: Look.boldFont
                        font.weight: Font.Bold
                    }
                }
            }

            Rectangle {
                id: tabBar
                x: 740 - width - 20
                y: 24
                width: tabRow.implicitWidth + 8
                height: 40
                radius: height / 2
                color: Colors.card
                border.width: 1
                border.color: Colors.hairline
                visible: island.expanded
                opacity: island.expanded ? 1 : 0

                Behavior on opacity {
                    NumberAnimation { duration: Motion.fade }
                }

                Rectangle {
                    id: tabPill
                    y: 4
                    height: parent.height - 8
                    width: tabRepeater.count > 0 && tabRepeater.itemAt(island.tabIndex) ? tabRepeater.itemAt(island.tabIndex).width : 0
                    x: tabRepeater.count > 0 && tabRepeater.itemAt(island.tabIndex) ? tabRepeater.itemAt(island.tabIndex).x + 4 : 0
                    radius: height / 2
                    color: Colors.selected
                    border.width: 1
                    border.color: Colors.hairline

                    Behavior on x {
                        NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.glide }
                    }

                    Behavior on width {
                        NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.glide }
                    }
                }

                Row {
                    id: tabRow
                    x: 4
                    y: 4
                    height: parent.height - 8
                    spacing: 2

                    Repeater {
                        id: tabRepeater
                        model: [{
                            "id": "music",
                            "label": "Media",
                            "icon": ""
                        }, {
                            "id": "settings",
                            "label": "Controls",
                            "icon": ""
                        }, {
                            "id": "calendar",
                            "label": "Calendar",
                            "icon": "\uf073"
                        }]

                        delegate: Item {
                            required property var modelData
                            required property int index
                            height: tabRow.height
                            width: tabContent.implicitWidth + 22

                            Row {
                                id: tabContent
                                anchors.centerIn: parent
                                spacing: 6

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: modelData.icon
                                    font.family: "Maple Mono NF"
                                    font.pixelSize: 14
                                    color: island.tab === modelData.id ? Colors.accentText : (tabHover.containsMouse ? Colors.fg : Colors.muted)

                                    Behavior on color {
                                        ColorAnimation { duration: Motion.quick }
                                    }
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: modelData.label
                                    font.pixelSize: 14
                                    font.family: island.tab === modelData.id ? Look.boldFont : Qt.application.font.family
                                    font.weight: island.tab === modelData.id ? Font.Bold : Font.DemiBold
                                    color: island.tab === modelData.id ? Colors.accentText : (tabHover.containsMouse ? Colors.fg : Colors.muted)

                                    Behavior on color {
                                        ColorAnimation { duration: Motion.quick }
                                    }
                                }
                            }

                            MouseArea {
                                id: tabHover
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: island.tab = modelData.id
                            }
                        }
                    }
                }
            }

            Row {
                id: cols
                x: 20
                y: 90
                transform: Translate {
                    y: island.expanded ? 0 : -18
                    Behavior on y { NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.glide } }
                }
                spacing: 16
                opacity: island.expanded ? 1 : 0
                visible: opacity > 0.01

                Behavior on opacity {
                    NumberAnimation { duration: Motion.fade }
                }

                    Column {
                        id: leftCol
                        width: 380
                        spacing: 0
                        transform: Translate { id: viewShift }

                        // forwards into a view or the next tab, backwards out of it
                        function slide(dir) {
                            viewEnter.stop()
                            viewShift.x = dir * 36
                            leftCol.opacity = 0
                            viewEnter.start()
                        }

                        ParallelAnimation {
                            id: viewEnter
                            NumberAnimation { target: viewShift; property: "x"; to: 0; duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.glide }
                            NumberAnimation { target: leftCol; property: "opacity"; to: 1; duration: Motion.fade }
                        }

                        property int lastTabIndex: 0

                        Connections {
                            target: island
                            function onTabChanged() {
                                const next = island.tabIndex
                                leftCol.slide(next >= leftCol.lastTabIndex ? 1 : -1)
                                leftCol.lastTabIndex = next
                            }
                            function onConnViewChanged() { leftCol.slide(island.connView === "" ? -1 : 1) }
                        }

                        Column {
                            id: musicTab
                            width: parent.width
                            spacing: 9
                            visible: island.tab === "music"

                            Item {
                                id: musicCard
                                width: parent.width
                                height: 176
                                visible: island.currentPlayer !== null
                                readonly property var cur: island.currentPlayer
                                readonly property real progress: cur && cur.length > 0 ? Math.min(1, cur.position / cur.length) : 0
                                readonly property bool playing: cur !== null && cur.playing
                                readonly property string art: cur !== null && cur.art ? cur.art : ""
                                readonly property string playerLabel: {
                                    if (!cur || !cur.name)
                                        return "Player"
                                    const base = cur.name.split(".")[0]
                                    return base.charAt(0).toUpperCase() + base.slice(1)
                                }
                                readonly property string glyph: {
                                    const n = cur ? cur.name.toLowerCase() : ""
                                    if (n.includes("chromium") || n.includes("chrome") || n.includes("brave"))
                                        return "\uf268"
                                    if (n.includes("firefox"))
                                        return "\uf269"
                                    if (n.includes("spotify"))
                                        return "\uf1bc"
                                    if (n.includes("mpv") || n.includes("vlc"))
                                        return "\uf008"
                                    return "\uf001"
                                }

                                ClippingRectangle {
                                    anchors.fill: parent
                                    radius: Colors.cardRadius
                                    color: Colors.alpha(Colors.fg, "06")

                                    Image {
                                        id: bgBlurSrc
                                        anchors.fill: parent
                                        source: musicCard.art
                                        sourceSize: Qt.size(48, 48)
                                        fillMode: Image.PreserveAspectCrop
                                        visible: false
                                        asynchronous: true
                                    }

                                    MultiEffect {
                                        anchors.fill: parent
                                        visible: bgBlurSrc.status === Image.Ready
                                        source: bgBlurSrc
                                        blurEnabled: true
                                        blur: 1.0
                                        blurMax: 64
                                        saturation: 0.25
                                        autoPaddingEnabled: false
                                    }

                                    Rectangle {
                                        anchors.fill: parent
                                        visible: bgBlurSrc.status === Image.Ready
                                        gradient: Gradient {
                                            GradientStop {
                                                position: 0.0
                                                color: Colors.alpha(Colors.bg, "88")
                                            }
                                            GradientStop {
                                                position: 1.0
                                                color: Colors.alpha(Colors.bg, "d9")
                                            }
                                        }
                                    }
                                }

                                Column {
                                    anchors.fill: parent
                                    anchors.margins: 14
                                    spacing: 10

                                    /* Top row: album art + track metadata + player badge */
                                    Item {
                                        width: parent.width
                                        height: 64

                                        ClippingRectangle {
                                            id: coverArt
                                            width: 64
                                            height: 64
                                            radius: Colors.cardRadius
                                            color: Colors.alpha(Colors.accent, "1f")
                                            anchors.left: parent.left
                                            anchors.verticalCenter: parent.verticalCenter

                                            Image {
                                                id: discArt
                                                anchors.fill: parent
                                                source: musicCard.art
                                                sourceSize: Qt.size(160, 160)
                                                fillMode: Image.PreserveAspectCrop
                                                asynchronous: true
                                                visible: status === Image.Ready
                                            }

                                            Text {
                                                anchors.centerIn: parent
                                                visible: discArt.status !== Image.Ready
                                                text: "\uf001"
                                                font.family: "Maple Mono NF"
                                                font.pixelSize: 22
                                                color: Colors.alpha(Colors.accent, "cc")
                                            }

                                            Rectangle {
                                                anchors.fill: parent
                                                radius: Colors.cardRadius
                                                color: "transparent"
                                                border.width: 1
                                                border.color: Colors.alpha(Colors.fg, "22")
                                            }
                                        }

                                        Column {
                                            anchors.left: coverArt.right
                                            anchors.leftMargin: 12
                                            anchors.right: parent.right
                                            anchors.verticalCenter: parent.verticalCenter
                                            spacing: 3

                                            Rectangle {
                                                width: playerBadgeRow.implicitWidth + 14
                                                height: 18
                                                radius: Colors.controlRadius
                                                color: (island.players.length > 1 && glyphHover.containsMouse) ? Colors.alpha(Colors.accent, "33") : Colors.alpha(Colors.fg, "14")
                                                border.width: 1
                                                border.color: Colors.hairline

                                                Behavior on color { ColorAnimation { duration: Motion.quick } }

                                                Row {
                                                    id: playerBadgeRow
                                                    anchors.centerIn: parent
                                                    spacing: 5

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: musicCard.glyph
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 12
                                                        color: Colors.accent
                                                    }

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: musicCard.playerLabel + (island.players.length > 1 ? (" (" + (island.playerIndex + 1) + "/" + island.players.length + ")") : "")
                                                        font.pixelSize: 12
                                                        font.family: Look.boldFont
                                                        font.weight: Font.Bold
                                                        color: Colors.fg
                                                        opacity: 0.9
                                                    }
                                                }

                                                MouseArea {
                                                    id: glyphHover
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    enabled: island.players.length > 1
                                                    cursorShape: island.players.length > 1 ? Qt.PointingHandCursor : Qt.ArrowCursor
                                                    onClicked: island.nextPlayer()
                                                }
                                            }

                                            Text {
                                                width: parent.width
                                                text: musicCard.cur ? musicCard.cur.title : ""
                                                color: Colors.fg
                                                font.pixelSize: 15
                                                font.family: Look.boldFont
                                                font.weight: Font.Bold
                                                elide: Text.ElideRight
                                            }

                                            Text {
                                                width: parent.width
                                                text: {
                                                    if (!musicCard.cur)
                                                        return ""
                                                    const a = musicCard.cur.artist || ""
                                                    const al = musicCard.cur.album || ""
                                                    return (a.length > 0 && al.length > 0) ? (a + " \u00b7 " + al) : (a.length > 0 ? a : al)
                                                }
                                                color: Colors.fg
                                                opacity: 0.72
                                                font.pixelSize: 14
                                                elide: Text.ElideRight
                                            }
                                        }
                                    }

                                    /* Middle row: unified horizontal seek slider with timestamps */
                                    Item {
                                        width: parent.width
                                        height: 20

                                        Text {
                                            id: posText
                                            anchors.left: parent.left
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 34
                                            text: island.fmtTime(musicCard.cur ? musicCard.cur.position : 0)
                                            font.family: "Maple Mono NF"
                                            font.pixelSize: 12
                                            color: Colors.fg
                                            opacity: 0.72
                                        }

                                        Slider {
                                            anchors.left: posText.right
                                            anchors.leftMargin: 8
                                            anchors.right: lenText.left
                                            anchors.rightMargin: 8
                                            anchors.verticalCenter: parent.verticalCenter
                                            value: musicCard.progress
                                            step: 0.03
                                            onMoved: (v) => {
                                                if (musicCard.cur && musicCard.cur.length > 0)
                                                    island.seek(musicCard.cur.name, v * musicCard.cur.length)
                                            }
                                        }

                                        Text {
                                            id: lenText
                                            anchors.right: parent.right
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 34
                                            horizontalAlignment: Text.AlignRight
                                            text: island.fmtTime(musicCard.cur ? musicCard.cur.length : 0)
                                            font.family: "Maple Mono NF"
                                            font.pixelSize: 12
                                            color: Colors.fg
                                            opacity: 0.72
                                        }
                                    }

                                    /* Bottom row: dedicated tactile transport controls */
                                    Row {
                                        id: ctlRow
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        height: 42
                                        spacing: 10

                                        Rectangle {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 32
                                            height: 32
                                            radius: Colors.cardRadius
                                            color: island.shuffleOn ? Colors.alpha(Colors.accent, "2e") : (shufBtnHover.containsMouse ? Colors.alpha(Colors.fg, "14") : "transparent")
                                            border.width: 1
                                            border.color: Colors.hairline

                                            Behavior on color { ColorAnimation { duration: Motion.quick } }

                                            Text {
                                                anchors.centerIn: parent
                                                text: "\uf074"
                                                font.family: "Maple Mono NF"
                                                font.pixelSize: 14
                                                color: island.shuffleOn ? Colors.accent : (shufBtnHover.containsMouse ? Colors.fg : Colors.muted)
                                            }

                                            MouseArea {
                                                id: shufBtnHover
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: island.toggleShuffle(musicCard.cur ? musicCard.cur.name : "")
                                            }
                                        }

                                        Rectangle {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 34
                                            height: 34
                                            radius: Colors.cardRadius
                                            color: prevHover.containsMouse ? Colors.alpha(Colors.fg, "16") : "transparent"

                                            Behavior on color { ColorAnimation { duration: Motion.quick } }

                                            Text {
                                                anchors.centerIn: parent
                                                text: "\uf048"
                                                font.family: "Maple Mono NF"
                                                font.pixelSize: 15
                                                color: prevHover.containsMouse ? Colors.accent : Colors.fg
                                            }

                                            MouseArea {
                                                id: prevHover
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: island.pc(["previous"], musicCard.cur ? musicCard.cur.name : "")
                                            }
                                        }

                                        Rectangle {
                                            id: playSquare
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 42
                                            height: 42
                                            radius: musicCard.playing ? 13 : 21
                                            color: playHover.containsMouse ? Colors.alpha(Colors.accent, "d9") : Colors.accent

                                            Behavior on radius {
                                                NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop }
                                            }

                                            Behavior on color { ColorAnimation { duration: Motion.quick } }

                                            Text {
                                                anchors.centerIn: parent
                                                leftPadding: musicCard.playing ? 0 : 2
                                                text: musicCard.cur && musicCard.cur.playing ? "\uf04c" : "\uf04b"
                                                font.family: "Maple Mono NF"
                                                font.pixelSize: 15
                                                color: Colors.bg
                                            }

                                            MouseArea {
                                                id: playHover
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: island.pc(["play-pause"], musicCard.cur ? musicCard.cur.name : "")
                                            }
                                        }

                                        Rectangle {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 34
                                            height: 34
                                            radius: Colors.cardRadius
                                            color: nextHover.containsMouse ? Colors.alpha(Colors.fg, "16") : "transparent"

                                            Behavior on color { ColorAnimation { duration: Motion.quick } }

                                            Text {
                                                anchors.centerIn: parent
                                                text: "\uf051"
                                                font.family: "Maple Mono NF"
                                                font.pixelSize: 15
                                                color: nextHover.containsMouse ? Colors.accent : Colors.fg
                                            }

                                            MouseArea {
                                                id: nextHover
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: island.pc(["next"], musicCard.cur ? musicCard.cur.name : "")
                                            }
                                        }

                                        Rectangle {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 32
                                            height: 32
                                            radius: Colors.cardRadius
                                            color: island.loopState > 0 ? Colors.alpha(Colors.accent, "2e") : (loopBtnHover.containsMouse ? Colors.alpha(Colors.fg, "14") : "transparent")
                                            border.width: 1
                                            border.color: Colors.hairline

                                            Behavior on color { ColorAnimation { duration: Motion.quick } }

                                            Text {
                                                anchors.centerIn: parent
                                                text: "\uf079"
                                                font.family: "Maple Mono NF"
                                                font.pixelSize: 14
                                                color: island.loopState > 0 ? Colors.accent : (loopBtnHover.containsMouse ? Colors.fg : Colors.muted)
                                            }

                                            Text {
                                                visible: island.loopState === 1
                                                anchors.right: parent.right
                                                anchors.bottom: parent.bottom
                                                anchors.rightMargin: 4
                                                anchors.bottomMargin: 2
                                                text: "1"
                                                font.pixelSize: 12
                                                font.family: Look.boldFont
                                                font.weight: Font.Bold
                                                color: Colors.accent
                                            }

                                            MouseArea {
                                                id: loopBtnHover
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: island.cycleLoop(musicCard.cur ? musicCard.cur.name : "")
                                            }
                                        }
                                    }
                                }
                            }

                            /* the lyrics belong to the active player, so they hide
                               while another one is paged in, and make room for
                               an open device or app list */
                            LyricsView {
                                width: parent.width
                                visible: shell.lyrics.length > 0 && musicCard.cur !== null && musicCard.cur.name === shell.playerName && !island.outOpen && !island.inOpen && !island.appsOpen
                                lines: shell.lyrics
                                synced: shell.lyricsSynced
                                currentLine: shell.lyricIndex
                                lyricPos: shell.lyricPos
                            }

                                                Row {
                                                    id: playerPager
                                                    visible: island.players.length > 1
                                                    x: (parent.width - width) / 2
                                                    height: 16
                                                    spacing: 7

                                                    Text {
                                                        id: pagerPrev
                                                        height: parent.height
                                                        verticalAlignment: Text.AlignVCenter
                                                        text: "\uf053"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 12
                                                        color: pagerPrevHover.containsMouse ? Colors.fg : Colors.alpha(Colors.muted, "99")

                                                        MouseArea {
                                                            id: pagerPrevHover
                                                            anchors.fill: parent
                                                            anchors.margins: -4
                                                            hoverEnabled: true
                                                            onClicked: island.prevPlayer()
                                                        }
                                                    }

                                                    Row {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        spacing: 5

                                                        Repeater {
                                                            model: island.players.length

                                                            delegate: Rectangle {
                                                                required property int index
                                                                width: 5
                                                                height: 5
                                                                radius: 2.5
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                color: index === island.playerIndex ? Colors.accent : Colors.alpha(Colors.fg, "33")

                                                                MouseArea {
                                                                    anchors.fill: parent
                                                                    anchors.margins: -3
                                                                    onClicked: island.playerIndex = index
                                                                }
                                                            }
                                                        }
                                                    }

                                                    Text {
                                                        id: pagerNext
                                                        height: parent.height
                                                        verticalAlignment: Text.AlignVCenter
                                                        text: "\uf054"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 12
                                                        color: pagerNextHover.containsMouse ? Colors.fg : Colors.alpha(Colors.muted, "99")

                                                        MouseArea {
                                                            id: pagerNextHover
                                                            anchors.fill: parent
                                                            anchors.margins: -4
                                                            hoverEnabled: true
                                                            onClicked: island.nextPlayer()
                                                        }
                                                    }
                                                }

                                                Rectangle {
                                                    visible: island.players.length === 0
                                                    width: parent.width
                                                    height: 76
                                                    radius: Colors.cardRadius
                                                    color: Colors.card
                                                    border.width: 1
                                                    border.color: Colors.hairline

                                                    Row {
                                                        anchors.centerIn: parent
                                                        spacing: 10

                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: "\uf001"
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 18
                                                            color: Colors.alpha(Colors.muted, "88")
                                                        }

                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: "Nothing playing"
                                                            color: Colors.muted
                                                            font.pixelSize: 14
                                                        }
                                                    }
                                                }
                                                Rectangle {
                                                    width: parent.width
                                                    height: 1
                                                    color: Colors.hairline
                                                }

                                                Text {
                                                    text: "Audio"
                                                    color: Colors.fg
                                                    font.pixelSize: 14
                                                    font.family: Look.boldFont
                                                    font.weight: Font.Bold
                                                }

                                                Item {
                                                    width: parent.width
                                                    height: 22

                                                    Text {
                                                        id: spkIcon
                                                        text: Wp.sinkMuted ? "\uf026" : "\uf028"
                                                        color: Wp.sinkMuted ? Colors.muted : Colors.accent
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 14
                                                        width: 18
                                                        horizontalAlignment: Text.AlignHCenter
                                                        anchors.left: parent.left
                                                        anchors.verticalCenter: parent.verticalCenter

                                                        MouseArea {
                                                            anchors.fill: parent
                                                            anchors.margins: -4
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: Wp.toggleSinkMute()
                                                        }
                                                    }

                                                    Text {
                                                        id: volPct
                                                        text: Wp.sinkMuted ? "Muted" : Math.round(Wp.sinkVol * 100) + "%"
                                                        color: Wp.sinkMuted ? Colors.accent : Colors.fg
                                                        font.pixelSize: 14
                                                        width: 38
                                                        horizontalAlignment: Text.AlignRight
                                                        anchors.right: parent.right
                                                        anchors.verticalCenter: parent.verticalCenter

                                                        MouseArea {
                                                            anchors.fill: parent
                                                            anchors.margins: -4
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: Wp.toggleSinkMute()
                                                        }
                                                    }

                                                    Slider {
                                                        id: track
                                                        anchors.left: spkIcon.right
                                                        anchors.leftMargin: 8
                                                        anchors.right: volPct.left
                                                        anchors.rightMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        value: Wp.sinkVol
                                                        muted: Wp.sinkMuted
                                                        onMoved: (v) => Wp.setSinkVolume(v)
                                                    }
                                                }

                                                Item {
                                                    width: parent.width
                                                    height: 22

                                                    Text {
                                                        id: micIcon
                                                        text: Wp.sourceMuted ? "\uf131" : "\uf130"
                                                        color: Wp.sourceMuted ? Colors.muted : Colors.accent
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 14
                                                        width: 18
                                                        horizontalAlignment: Text.AlignHCenter
                                                        anchors.left: parent.left
                                                        anchors.verticalCenter: parent.verticalCenter

                                                        MouseArea {
                                                            anchors.fill: parent
                                                            anchors.margins: -4
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: Wp.toggleSourceMute()
                                                        }
                                                    }

                                                    Text {
                                                        id: micPct
                                                        text: Wp.sourceMuted ? "Muted" : Math.round(Wp.sourceVol * 100) + "%"
                                                        color: Wp.sourceMuted ? Colors.accent : Colors.fg
                                                        font.pixelSize: 14
                                                        width: 38
                                                        horizontalAlignment: Text.AlignRight
                                                        anchors.right: parent.right
                                                        anchors.verticalCenter: parent.verticalCenter

                                                        MouseArea {
                                                            anchors.fill: parent
                                                            anchors.margins: -4
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: Wp.toggleSourceMute()
                                                        }
                                                    }

                                                    Slider {
                                                        id: micTrack
                                                        anchors.left: micIcon.right
                                                        anchors.leftMargin: 8
                                                        anchors.right: micPct.left
                                                        anchors.rightMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        value: Wp.sourceVol
                                                        muted: Wp.sourceMuted
                                                        onMoved: (v) => Wp.setSourceVolume(v)
                                                    }
                                                }

                                                Rectangle {
                                                    id: outDrop
                                                    width: parent.width
                                                    height: 30
                                                    radius: Colors.controlRadius
                                                    color: outDropHover.containsMouse || island.outOpen ? Colors.cardHover : Colors.card
                                                    border.width: 1
                                                    border.color: Colors.hairline

                                                    Behavior on color {
                                                        ColorAnimation { duration: Motion.quick }
                                                    }

                                                    Text {
                                                        id: outBadge
                                                        anchors.left: parent.left
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        width: 28
                                                        text: "\uf028"
                                                        font.family: "Maple Mono NF"
                                                        color: Colors.accent
                                                        font.pixelSize: 12
                                                        font.weight: Font.Bold
                                                    }

                                                    Text {
                                                        anchors.left: outBadge.right
                                                        anchors.leftMargin: 6
                                                        anchors.right: outChevron.left
                                                        anchors.rightMargin: 8
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: (Wp.sinks.find(s => s.def) ?? {
                                                            name: "\u2014"
                                                        }).name
                                                        color: Colors.fg
                                                        font.pixelSize: 14
                                                        elide: Text.ElideRight
                                                    }

                                                    Text {
                                                        id: outChevron
                                                        anchors.right: parent.right
                                                        anchors.rightMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: island.outOpen ? "\u25b4" : "\u25be"
                                                        color: Colors.muted
                                                        font.pixelSize: 14
                                                    }

                                                    MouseArea {
                                                        id: outDropHover
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: {
                                                            island.outOpen = !island.outOpen
                                                            island.inOpen = false
                                                        }
                                                    }
                                                }

                                                Column {
                                                    visible: island.outOpen
                                                    width: parent.width
                                                    height: island.outOpen ? implicitHeight : 0
                                                    opacity: island.outOpen ? 1 : 0
                                                    clip: true

                                                    Behavior on height {
                                                        NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.glide }
                                                    }

                                                    Behavior on opacity {
                                                        NumberAnimation { duration: Motion.fade }
                                                    }

                                                    Repeater {
                                                        model: Wp.sinks

                                                        delegate: Rectangle {
                                                            required property var modelData
                                                            width: parent.width
                                                            height: 24
                                                            radius: Colors.controlRadius
                                                            color: outHover.containsMouse ? Colors.cardHover : "transparent"

                                                            Rectangle {
                                                                id: dot
                                                                x: 8
                                                                width: 6
                                                                height: 6
                                                                radius: 3
                                                                y: parent.height / 2 - 3
                                                                color: modelData.def ? Colors.accent : "transparent"
                                                                border.width: 1
                                                                border.color: modelData.def ? Colors.accent : Colors.alpha(Colors.muted, "80")
                                                            }

                                                            Text {
                                                                anchors.left: dot.right
                                                                anchors.leftMargin: 8
                                                                anchors.right: parent.right
                                                                anchors.rightMargin: 6
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: modelData.name
                                                                color: modelData.def ? Colors.fg : Colors.muted
                                                                font.pixelSize: 14
                                                                elide: Text.ElideRight
                                                            }

                                                            MouseArea {
                                                                id: outHover
                                                                anchors.fill: parent
                                                                hoverEnabled: true
                                                                onClicked: {
                                                                    Wp.setDefault(modelData.id)
                                                                    island.outOpen = false
                                                                }
                                                            }
                                                        }
                                                    }
                                                }

                                                Rectangle {
                                                    id: inDrop
                                                    width: parent.width
                                                    height: 30
                                                    radius: Colors.controlRadius
                                                    color: inDropHover.containsMouse || island.inOpen ? Colors.cardHover : Colors.card
                                                    border.width: 1
                                                    border.color: Colors.hairline

                                                    Behavior on color {
                                                        ColorAnimation { duration: Motion.quick }
                                                    }

                                                    Text {
                                                        id: inBadge
                                                        anchors.left: parent.left
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        width: 28
                                                        text: "\uf130"
                                                        font.family: "Maple Mono NF"
                                                        color: Colors.accent
                                                        font.pixelSize: 12
                                                        font.weight: Font.Bold
                                                    }

                                                    Text {
                                                        anchors.left: inBadge.right
                                                        anchors.leftMargin: 6
                                                        anchors.right: inChevron.left
                                                        anchors.rightMargin: 8
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: (Wp.sources.find(s => s.def) ?? {
                                                            name: "\u2014"
                                                        }).name
                                                        color: Colors.fg
                                                        font.pixelSize: 14
                                                        elide: Text.ElideRight
                                                    }

                                                    Text {
                                                        id: inChevron
                                                        anchors.right: parent.right
                                                        anchors.rightMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: island.inOpen ? "\u25b4" : "\u25be"
                                                        color: Colors.muted
                                                        font.pixelSize: 14
                                                    }

                                                    MouseArea {
                                                        id: inDropHover
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: {
                                                            island.inOpen = !island.inOpen
                                                            island.outOpen = false
                                                        }
                                                    }
                                                }

                                                Column {
                                                    visible: island.inOpen
                                                    width: parent.width
                                                    height: island.inOpen ? implicitHeight : 0
                                                    opacity: island.inOpen ? 1 : 0
                                                    clip: true

                                                    Behavior on height {
                                                        NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.glide }
                                                    }

                                                    Behavior on opacity {
                                                        NumberAnimation { duration: Motion.fade }
                                                    }

                                                    Repeater {
                                                        model: Wp.sources

                                                        delegate: Rectangle {
                                                            required property var modelData
                                                            width: parent.width
                                                            height: 24
                                                            radius: Colors.controlRadius
                                                            color: inHover.containsMouse ? Colors.cardHover : "transparent"

                                                            Rectangle {
                                                                id: inDot
                                                                x: 8
                                                                width: 6
                                                                height: 6
                                                                radius: 3
                                                                y: parent.height / 2 - 3
                                                                color: modelData.def ? Colors.accent : "transparent"
                                                                border.width: 1
                                                                border.color: modelData.def ? Colors.accent : Colors.alpha(Colors.muted, "80")
                                                            }

                                                            Text {
                                                                anchors.left: inDot.right
                                                                anchors.leftMargin: 8
                                                                anchors.right: parent.right
                                                                anchors.rightMargin: 6
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: modelData.name
                                                                color: modelData.def ? Colors.fg : Colors.muted
                                                                font.pixelSize: 14
                                                                elide: Text.ElideRight
                                                            }

                                                            MouseArea {
                                                                id: inHover
                                                                anchors.fill: parent
                                                                hoverEnabled: true
                                                                onClicked: {
                                                                    Wp.setDefault(modelData.id)
                                                                    island.inOpen = false
                                                                }
                                                            }
                                                        }
                                                    }
                                                }

                                                Rectangle {
                                                    id: appsDrop
                                                    visible: Wp.sinkInputs.length > 0
                                                    width: parent.width
                                                    height: 30
                                                    radius: Colors.controlRadius
                                                    color: appsDropHover.containsMouse || island.appsOpen ? Colors.cardHover : Colors.card
                                                    border.width: 1
                                                    border.color: Colors.hairline

                                                    Behavior on color { ColorAnimation { duration: Motion.quick } }

                                                    Text {
                                                        id: appsBadge
                                                        anchors.left: parent.left
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        width: 34
                                                        text: "Apps"
                                                        color: Colors.fg
                                                        font.pixelSize: 14
                                                        font.family: Look.boldFont
                                                        font.weight: Font.Bold
                                                    }

                                                    Text {
                                                        anchors.left: appsBadge.right
                                                        anchors.leftMargin: 6
                                                        anchors.right: appsChevron.left
                                                        anchors.rightMargin: 8
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: Wp.sinkInputs.length === 1 ? Wp.sinkInputs[0].name : (Wp.sinkInputs.length + " active apps")
                                                        color: Colors.fg
                                                        font.pixelSize: 14
                                                        elide: Text.ElideRight
                                                    }

                                                    Text {
                                                        id: appsChevron
                                                        anchors.right: parent.right
                                                        anchors.rightMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: island.appsOpen ? "\u25b4" : "\u25be"
                                                        color: Colors.muted
                                                        font.pixelSize: 14
                                                    }

                                                    MouseArea {
                                                        id: appsDropHover
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: {
                                                            island.appsOpen = !island.appsOpen
                                                            island.outOpen = false
                                                            island.inOpen = false
                                                        }
                                                    }
                                                }

                                                Column {
                                                    visible: island.appsOpen && Wp.sinkInputs.length > 0
                                                    width: parent.width
                                                    height: visible ? implicitHeight : 0
                                                    opacity: visible ? 1 : 0
                                                    spacing: 6
                                                    clip: true

                                                    Behavior on height { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.glide } }
                                                    Behavior on opacity { NumberAnimation { duration: Motion.fade } }

                                                    Repeater {
                                                        model: Wp.sinkInputs

                                                        delegate: Item {
                                                            required property var modelData
                                                            width: parent.width
                                                            height: 36

                                                            Text {
                                                                id: appMuteIcon
                                                                anchors.left: parent.left
                                                                anchors.leftMargin: 4
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                width: 16
                                                                horizontalAlignment: Text.AlignHCenter
                                                                text: modelData.muted ? "\uf026" : "\uf028"
                                                                font.family: "Maple Mono NF"
                                                                font.pixelSize: 14
                                                                color: modelData.muted ? Colors.muted : Colors.accent

                                                                MouseArea {
                                                                    anchors.fill: parent
                                                                    anchors.margins: -4
                                                                    cursorShape: Qt.PointingHandCursor
                                                                    onClicked: Wp.toggleSinkInputMute(modelData.id)
                                                                }
                                                            }

                                                            Column {
                                                                anchors.left: appMuteIcon.right
                                                                anchors.leftMargin: 8
                                                                anchors.right: appPctText.left
                                                                anchors.rightMargin: 8
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                spacing: 1

                                                                Text {
                                                                    width: parent.width
                                                                    text: modelData.name
                                                                    color: modelData.muted ? Colors.muted : Colors.fg
                                                                    font.pixelSize: 12
                                                                    elide: Text.ElideRight
                                                                }

                                                                Slider {
                                                                    width: parent.width
                                                                    value: modelData.vol
                                                                    muted: modelData.muted
                                                                    onMoved: (v) => Wp.setSinkInputVolume(modelData.id, v)
                                                                }
                                                            }

                                                            Text {
                                                                id: appPctText
                                                                anchors.right: parent.right
                                                                anchors.rightMargin: 4
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                width: 34
                                                                horizontalAlignment: Text.AlignRight
                                                                text: modelData.muted ? "Muted" : Math.round(modelData.vol * 100) + "%"
                                                                color: modelData.muted ? Colors.accent : Colors.muted
                                                                font.pixelSize: 12
                                                            }
                                                        }
                                                    }
                                                }

                        }

                        Column {
                            id: settingsTab
                            width: parent.width
                            spacing: 10
                            visible: island.tab === "settings"

                                                Column {
                                                    id: controls
                                                    width: parent.width
                                                    spacing: 8
                                                    visible: island.connView === ""

                                                    Row {
                                                        spacing: 8

                                                        Tile {
                                                            width: (controls.width - 8) / 2
                                                            order: 0
                                                            // on a cable the radio is a detail, so it is not the headline
                                                            readonly property bool wired: /^(en|eth)/.test(shell.connDev)
                                                            icon: wired ? "\uf0e8" : "\uf1eb"
                                                            title: wired || shell.wifiDev === "" ? "Network" : "Wi-Fi"
                                                            subtitle: wired ? "By cable" : (shell.wifiDev === "" ? "Not connected" : shell.wifiOn ? (shell.wifiSsid.length > 0 ? shell.wifiSsid : "Not connected") : "Off")
                                                            active: wired || (shell.wifiDev !== "" && shell.wifiOn)
                                                            toggles: !wired && shell.wifiDev !== ""
                                                            onToggled: shell.toggleWifiRadio()
                                                            onOpened: island.connView = "wifi"
                                                        }

                                                        Tile {
                                                            width: (controls.width - 8) / 2
                                                            order: 1
                                                            icon: "\uf293"
                                                            title: "Bluetooth"
                                                            subtitle: {
                                                                if (!shell.btOn)
                                                                    return "Off"
                                                                const conns = shell.btDevices.filter(d => d.connected)
                                                                if (conns.length === 1)
                                                                    return conns[0].name
                                                                if (conns.length > 1)
                                                                    return conns.length + " connected"
                                                                return "On"
                                                            }
                                                            active: shell.btOn
                                                            toggles: true
                                                            onToggled: shell.toggleBtPower()
                                                            onOpened: island.connView = "bt"
                                                        }
                                                    }

                                                    Row {
                                                        spacing: 8

                                                        Tile {
                                                            width: (controls.width - 24) / 4
                                                            order: 2
                                                            compact: true
                                                            icon: "\uf186"
                                                            title: "Night light"
                                                            active: shell.nightLight
                                                            toggles: true
                                                            onToggled: nightLightToggle.running = true
                                                            onOpened: island.connView = "nightlight"
                                                        }

                                                        Tile {
                                                            width: (controls.width - 24) / 4
                                                            order: 3
                                                            compact: true
                                                            icon: "\uf1f6"
                                                            title: "Quiet"
                                                            active: shell.dnd
                                                            toggles: true
                                                            hasView: false
                                                            onToggled: shell.setDnd(!shell.dnd)
                                                        }

                                                        Tile {
                                                            width: (controls.width - 24) / 4
                                                            order: 4
                                                            compact: true
                                                            icon: "\uf0f4"
                                                            title: "Stay awake"
                                                            active: shell.caffeine
                                                            toggles: true
                                                            hasView: false
                                                            onToggled: caffeineToggle.running = true
                                                        }

                                                        Tile {
                                                            width: (controls.width - 24) / 4
                                                            order: 5
                                                            compact: true
                                                            status: shell.recording ? shell.fmtDuration(shell.recordSecs) : ""
                                                            icon: "\uf03d"
                                                            title: "Record"
                                                            active: shell.recording
                                                            alert: true
                                                            onOpened: island.connView = "recording"
                                                        }
                                                    }

                                                    Row {
                                                        spacing: 8

                                                        Tile {
                                                            width: (controls.width - 24) / 4
                                                            order: 6
                                                            compact: true
                                                            status: shell.timerRemaining > 0 ? shell.fmtDuration(shell.timerRemaining) : ""
                                                            icon: "\uf252"
                                                            title: "Timer"
                                                            active: shell.timerRemaining > 0
                                                            onOpened: island.connView = "timer"
                                                        }

                                                        Tile {
                                                            width: (controls.width - 24) / 4
                                                            order: 7
                                                            compact: true
                                                            icon: "\uf030"
                                                            title: "Screenshot"
                                                            onOpened: island.connView = "capture"
                                                        }

                                                        Tile {
                                                            width: (controls.width - 24) / 4
                                                            order: 8
                                                            compact: true
                                                            icon: "\uf249"
                                                            title: "Notes"
                                                            onOpened: island.connView = "notes"
                                                        }

                                                        Tile {
                                                            id: darkTile
                                                            width: (controls.width - 24) / 4
                                                            order: 9
                                                            compact: true
                                                            icon: "\uf042"
                                                            title: "Dark mode"
                                                            active: shell.riceMode !== "light"
                                                            toggles: true
                                                            hasView: false
                                                            onToggled: {
                                                                shell.waveFrom(darkTile, { x: width / 2, y: height / 2 })
                                                                shell.setRiceMode(shell.riceMode === "light" ? "dark" : "light")
                                                            }
                                                        }
                                                    }

                                                    Row {
                                                        spacing: 8

                                                        Tile {
                                                            width: (controls.width - 8) / 2
                                                            order: 10
                                                            icon: "\ue22b"
                                                            title: "Wallpaper"
                                                            subtitle: shell.precacheJob.running === true
                                                                ? (shell.precacheJob.total ? `Caching ${shell.precacheJob.done}/${shell.precacheJob.total}` : "Caching colours")
                                                                : (shell.walCycleEnabled && shell.walCycleMins > 0 ? "Changes by itself" : "Stays the same")
                                                            active: shell.precacheJob.running === true
                                                            onOpened: shell.openSettings("appearance")
                                                        }

                                                        Tile {
                                                            width: (controls.width - 8) / 2
                                                            order: 11
                                                            icon: "\uf013"
                                                            title: "Settings"
                                                            subtitle: "Everything else"
                                                            onOpened: shell.openSettings("")
                                                        }
                                                    }

                                                    Drives {
                                                        width: controls.width
                                                        onOpened: island.closeOverlays()
                                                    }

                                                    Tile {
                                                        visible: (shell.updates.behind ?? 0) > 0 || shell.updateJob.running === true
                                                        width: controls.width
                                                        order: 12
                                                        icon: "\uf019"
                                                        title: shell.updateJob.running === true ? "Updating" : "Update ready"
                                                        subtitle: shell.updateJob.running === true ? shell.updateJob.step : "See what is new"
                                                        onOpened: shell.openSettings("updates")
                                                    }

                                                    // only turns up when something needs doing
                                                    Tile {
                                                        visible: health.trouble
                                                        width: controls.width
                                                        order: 12
                                                        icon: "\uf071"
                                                        title: health.verdict
                                                        subtitle: "See what is using it"
                                                        active: true
                                                        alert: true
                                                        onOpened: shell.openSettings("computer")
                                                    }
                                                }

                                                Rectangle {
                                                    visible: island.connView === "nightlight"
                                                    width: parent.width
                                                    height: 32
                                                    radius: Colors.controlRadius
                                                    color: nlBackHover.containsMouse ? Colors.card : "transparent"

                                                    Behavior on color { ColorAnimation { duration: Motion.quick } }

                                                    Text {
                                                        id: nlBack
                                                        anchors.left: parent.left
                                                        anchors.leftMargin: 8
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "\uf060"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 14
                                                        color: nlBackHover.containsMouse ? Colors.accent : Colors.muted
                                                    }

                                                    Text {
                                                        anchors.left: nlBack.right
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "Night Light"
                                                        font.pixelSize: 14
                                                        font.family: Look.boldFont
                                                        font.weight: Font.Bold
                                                        color: Colors.fg
                                                    }

                                                    MouseArea {
                                                        id: nlBackHover
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: island.connView = ""
                                                    }
                                                }

                                                Row {
                                                    visible: island.connView === "nightlight"
                                                    width: parent.width
                                                    spacing: 6

                                                    Repeater {
                                                        model: [
                                                            { id: "off", label: "Off" },
                                                            { id: "on", label: "On" },
                                                            { id: "auto", label: "Auto" }
                                                        ]

                                                        delegate: Rectangle {
                                                            required property var modelData
                                                            readonly property bool selected: shell.nightMode === modelData.id
                                                            width: (settingsTab.width - 12) / 3
                                                            height: 28
                                                            radius: Colors.controlRadius
                                                            color: selected ? Colors.selected : (nlModeHover.containsMouse ? Colors.cardHover : Colors.card)
                                                            border.width: 1
                                                            border.color: Colors.hairline

                                                            Behavior on color { ColorAnimation { duration: Motion.quick } }

                                                            Text {
                                                                anchors.centerIn: parent
                                                                text: modelData.label
                                                                font.pixelSize: 12
                                                                font.family: selected ? Look.boldFont : Qt.application.font.family
                                                                font.weight: selected ? Font.Bold : Font.Normal
                                                                color: selected ? Colors.accentText : Colors.muted
                                                            }

                                                            MouseArea {
                                                                id: nlModeHover
                                                                anchors.fill: parent
                                                                hoverEnabled: true
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: shell.setNightMode(modelData.id)
                                                            }
                                                        }
                                                    }
                                                }

                                                /* temperature: right is warmer */
                                                Item {
                                                    visible: island.connView === "nightlight"
                                                    width: parent.width
                                                    height: 22

                                                    Text {
                                                        id: nlTempIcon
                                                        text: "\uf2c9"
                                                        color: shell.nightLight ? Colors.accent : Colors.muted
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 15
                                                        width: 18
                                                        horizontalAlignment: Text.AlignHCenter
                                                        anchors.left: parent.left
                                                        anchors.verticalCenter: parent.verticalCenter
                                                    }

                                                    Text {
                                                        id: nlTempLabel
                                                        text: shell.nightTemp + "K"
                                                        color: Colors.fg
                                                        font.pixelSize: 14
                                                        width: 42
                                                        horizontalAlignment: Text.AlignRight
                                                        anchors.right: parent.right
                                                        anchors.verticalCenter: parent.verticalCenter
                                                    }

                                                    Slider {
                                                        anchors.left: nlTempIcon.right
                                                        anchors.leftMargin: 8
                                                        anchors.right: nlTempLabel.left
                                                        anchors.rightMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        muted: !shell.nightLight
                                                        step: 100 / 3500
                                                        value: (6000 - shell.nightTemp) / 3500
                                                        onMoved: (v) => shell.setNightTemp(6000 - v * 3500)
                                                    }
                                                }

                                                /* Scratchpad subview */
                                                Rectangle {
                                                    visible: island.connView === "notes"
                                                    width: parent.width
                                                    height: 32
                                                    radius: Colors.controlRadius
                                                    color: notesBackHover.containsMouse ? Colors.card : "transparent"

                                                    Behavior on color { ColorAnimation { duration: Motion.quick } }

                                                    MouseArea {
                                                        id: notesBackHover
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: island.connView = ""
                                                    }

                                                    Text {
                                                        id: notesBack
                                                        anchors.left: parent.left
                                                        anchors.leftMargin: 8
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "\uf060"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 14
                                                        color: notesBackHover.containsMouse ? Colors.accent : Colors.muted
                                                    }

                                                    Text {
                                                        anchors.left: notesBack.right
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "Notes"
                                                        font.pixelSize: 14
                                                        font.family: Look.boldFont
                                                        font.weight: Font.Bold
                                                        color: Colors.fg
                                                    }

                                                    Rectangle {
                                                        visible: shell.scratchNote.length > 0
                                                        anchors.right: parent.right
                                                        anchors.rightMargin: 4
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        z: 1
                                                        width: noteClrLbl.implicitWidth + 14
                                                        height: 20
                                                        radius: Colors.controlRadius
                                                        color: noteClrHover.containsMouse ? Colors.alpha(Colors.danger, "2e") : Colors.card

                                                        Text {
                                                            id: noteClrLbl
                                                            anchors.centerIn: parent
                                                            text: "Clear"
                                                            font.pixelSize: 12
                                                            color: noteClrHover.containsMouse ? Colors.danger : Colors.muted
                                                        }

                                                        MouseArea {
                                                            id: noteClrHover
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: {
                                                                scratchEdit.text = ""
                                                                shell.updateScratchNote("")
                                                            }
                                                        }
                                                    }
                                                }

                                                Rectangle {
                                                    visible: island.connView === "notes"
                                                    width: parent.width
                                                    height: 220
                                                    radius: Colors.cardRadius
                                                    color: Colors.card
                                                    border.width: 1
                                                    border.color: Colors.hairline

                                                    Flickable {
                                                        id: scratchFlick
                                                        anchors.fill: parent
                                                        anchors.margins: 10
                                                        contentWidth: width
                                                        contentHeight: Math.max(height, scratchEdit.implicitHeight)
                                                        clip: true
                                                        boundsBehavior: Flickable.StopAtBounds

                                                        Text {
                                                            visible: scratchEdit.text.length === 0
                                                            text: "Jot something down\u2026"
                                                            color: Colors.muted
                                                            font.pixelSize: 14
                                                        }

                                                        TextEdit {
                                                            id: scratchEdit
                                                            width: scratchFlick.width
                                                            height: Math.max(scratchFlick.height, implicitHeight)
                                                            text: shell.scratchNote
                                                            color: Colors.fg
                                                            selectionColor: Colors.accent
                                                            selectedTextColor: Colors.bg
                                                            font.pixelSize: 14
                                                            wrapMode: TextEdit.Wrap
                                                            selectByMouse: true
                                                            onTextChanged: shell.updateScratchNote(text)
                                                        }
                                                    }
                                                }

                                                /* Display-aware brightness slider: only shown when a
                                                   backlight or DDC/CI display is actually present */
                                                Column {
                                                    visible: island.connView === "" && shell.brightAvailable
                                                    width: parent.width
                                                    spacing: 6

                                                    Text {
                                                        text: "Display"
                                                        color: Colors.fg
                                                        font.pixelSize: 14
                                                        font.family: Look.boldFont
                                                        font.weight: Font.Bold
                                                    }

                                                    Item {
                                                        width: parent.width
                                                        height: 22

                                                        Text {
                                                            id: brightIcon
                                                            text: "\uf185"
                                                            color: Colors.accent
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 15
                                                            width: 18
                                                            horizontalAlignment: Text.AlignHCenter
                                                            anchors.left: parent.left
                                                            anchors.verticalCenter: parent.verticalCenter
                                                        }

                                                        Text {
                                                            id: brightPct
                                                            text: Math.round(shell.brightVal * 100) + "%"
                                                            color: Colors.fg
                                                            font.pixelSize: 14
                                                            width: 38
                                                            horizontalAlignment: Text.AlignRight
                                                            anchors.right: parent.right
                                                            anchors.verticalCenter: parent.verticalCenter
                                                        }

                                                        Slider {
                                                            id: brightTrack
                                                            anchors.left: brightIcon.right
                                                            anchors.leftMargin: 8
                                                            anchors.right: brightPct.left
                                                            anchors.rightMargin: 10
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            value: shell.brightVal
                                                            onMoved: (v) => shell.setBrightness(v)
                                                        }
                                                    }
                                                }

                                                /* Timer subview */
                                                Rectangle {
                                                    visible: island.connView === "timer"
                                                    width: parent.width
                                                    height: 32
                                                    radius: Colors.controlRadius
                                                    color: timerBackHover.containsMouse ? Colors.card : "transparent"

                                                    Behavior on color { ColorAnimation { duration: Motion.quick } }

                                                    Text {
                                                        id: timerBack
                                                        anchors.left: parent.left
                                                        anchors.leftMargin: 8
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "\uf060"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 14
                                                        color: timerBackHover.containsMouse ? Colors.accent : Colors.muted

                                                        Behavior on color { ColorAnimation { duration: Motion.quick } }
                                                    }

                                                    Text {
                                                        anchors.left: timerBack.right
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "Timer"
                                                        font.pixelSize: 14
                                                        font.family: Look.boldFont
                                                        font.weight: Font.Bold
                                                        color: Colors.fg
                                                    }

                                                    MouseArea {
                                                        id: timerBackHover
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: island.connView = ""
                                                    }
                                                }

                                                Rectangle {
                                                    visible: island.connView === "timer"
                                                    width: parent.width
                                                    height: 70
                                                    radius: Colors.cardRadius
                                                    color: Colors.card
                                                    border.width: 1
                                                    border.color: Colors.hairline

                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: shell.timerRemaining > 0 ? shell.fmtDuration(shell.timerRemaining) : "00:00"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 22
                                                        font.weight: Font.Bold
                                                        color: shell.timerRemaining > 0 ? (shell.timerRunning ? Colors.accent : Colors.fg) : Colors.muted
                                                    }
                                                }

                                                Row {
                                                    visible: island.connView === "timer"
                                                    width: parent.width
                                                    spacing: 8

                                                    Repeater {
                                                        model: [
                                                            { label: "5m", secs: 300, name: "5m Timer" },
                                                            { label: "15m", secs: 900, name: "15m Timer" },
                                                            { label: "25m", secs: 1500, name: "Pomodoro" },
                                                            { label: "45m", secs: 2700, name: "45m Focus" }
                                                        ]

                                                        delegate: Rectangle {
                                                            required property var modelData
                                                            width: (parent.width - 24) / 4
                                                            height: 34
                                                            radius: Colors.cardRadius
                                                            color: presetHover.containsMouse ? Colors.cardHover : Colors.card
                                                            border.width: 1
                                                            border.color: Colors.hairline

                                                            Behavior on color { ColorAnimation { duration: Motion.quick } }

                                                            Text {
                                                                anchors.centerIn: parent
                                                                text: modelData.label
                                                                font.pixelSize: 14
                                                                font.family: Look.boldFont
                                                                font.weight: Font.Bold
                                                                color: presetHover.containsMouse ? Colors.accent : Colors.fg
                                                            }

                                                            MouseArea {
                                                                id: presetHover
                                                                anchors.fill: parent
                                                                hoverEnabled: true
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: shell.startTimer(modelData.secs, modelData.name)
                                                            }
                                                        }
                                                    }
                                                }

                                                Row {
                                                    visible: island.connView === "timer" && shell.timerRemaining > 0
                                                    width: parent.width
                                                    spacing: 8

                                                    Rectangle {
                                                        width: (parent.width - 8) / 2
                                                        height: 36
                                                        radius: Colors.cardRadius
                                                        color: Colors.selected
                                                        border.width: 1
                                                        border.color: Colors.hairline

                                                        Text {
                                                            anchors.centerIn: parent
                                                            text: shell.timerRunning ? "\uf04c  Pause" : "\uf04b  Resume"
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 14
                                                            color: Colors.accentText
                                                        }

                                                        MouseArea {
                                                            anchors.fill: parent
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: shell.toggleTimerPause()
                                                        }
                                                    }

                                                    Rectangle {
                                                        width: (parent.width - 8) / 2
                                                        height: 36
                                                        radius: Colors.cardRadius
                                                        color: Colors.card
                                                        border.width: 1
                                                        border.color: Colors.hairline

                                                        Text {
                                                            anchors.centerIn: parent
                                                            text: "\uf00d  Cancel"
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 14
                                                            color: Colors.muted
                                                        }

                                                        MouseArea {
                                                            anchors.fill: parent
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: shell.cancelTimer()
                                                        }
                                                    }
                                                }

                                                /* Capture subview */
                                                Rectangle {
                                                    visible: island.connView === "capture"
                                                    width: parent.width
                                                    height: 32
                                                    radius: Colors.controlRadius
                                                    color: capBackHover.containsMouse ? Colors.card : "transparent"

                                                    Behavior on color { ColorAnimation { duration: Motion.quick } }

                                                    Text {
                                                        id: capBack
                                                        anchors.left: parent.left
                                                        anchors.leftMargin: 8
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "\uf060"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 14
                                                        color: capBackHover.containsMouse ? Colors.accent : Colors.muted

                                                        Behavior on color { ColorAnimation { duration: Motion.quick } }
                                                    }

                                                    Text {
                                                        anchors.left: capBack.right
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "Screenshot"
                                                        font.pixelSize: 14
                                                        font.family: Look.boldFont
                                                        font.weight: Font.Bold
                                                        color: Colors.fg
                                                    }

                                                    MouseArea {
                                                        id: capBackHover
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: island.connView = ""
                                                    }
                                                }

                                                Grid {
                                                    visible: island.connView === "capture"
                                                    width: parent.width
                                                    columns: 2
                                                    spacing: 8

                                                    Repeater {
                                                        model: [
                                                            { icon: "\uf125", label: "Region", sub: "Select area", kind: "region" },
                                                            { icon: "\uf108", label: "Screen", sub: "Full display", kind: "screen" },
                                                            { icon: "\uf2d0", label: "Window", sub: "Active window", kind: "window" },
                                                            { icon: "\uf1fb", label: "Color Picker", sub: "Copy hex code", kind: "color" }
                                                        ]

                                                        delegate: Rectangle {
                                                            required property var modelData
                                                            width: (settingsTab.width - 8) / 2
                                                            height: 54
                                                            radius: Colors.cardRadius
                                                            color: capActHover.containsMouse ? Colors.cardHover : Colors.card
                                                            border.width: 1
                                                            border.color: Colors.hairline

                                                            Behavior on color { ColorAnimation { duration: Motion.quick } }
                                                            Behavior on border.color { ColorAnimation { duration: Motion.quick } }

                                                            Text {
                                                                id: capActIcon
                                                                x: 12
                                                                width: 22
                                                                horizontalAlignment: Text.AlignHCenter
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: modelData.icon
                                                                font.family: "Maple Mono NF"
                                                                font.pixelSize: 18
                                                                color: capActHover.containsMouse ? Colors.accent : Colors.muted
                                                            }

                                                            Column {
                                                                anchors.left: capActIcon.right
                                                                anchors.leftMargin: 10
                                                                anchors.right: parent.right
                                                                anchors.rightMargin: 10
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                spacing: 2

                                                                Text {
                                                                    width: parent.width
                                                                    elide: Text.ElideRight
                                                                    text: modelData.label
                                                                    font.pixelSize: 14
                                                                    font.family: Look.boldFont
                                                                    font.weight: Font.Bold
                                                                    color: Colors.fg
                                                                }

                                                                Text {
                                                                    width: parent.width
                                                                    elide: Text.ElideRight
                                                                    text: modelData.sub
                                                                    font.pixelSize: 12
                                                                    color: Colors.muted
                                                                }
                                                            }

                                                            MouseArea {
                                                                id: capActHover
                                                                anchors.fill: parent
                                                                hoverEnabled: true
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: shell.captureScreen(modelData.kind)
                                                            }
                                                        }
                                                    }
                                                }

                                                Rectangle {
                                                    visible: island.connView === "recording"
                                                    width: parent.width
                                                    height: 32
                                                    radius: Colors.controlRadius
                                                    color: recBackHover.containsMouse ? Colors.card : "transparent"

                                                    Behavior on color { ColorAnimation { duration: Motion.quick } }

                                                    Text {
                                                        id: recBack
                                                        anchors.left: parent.left
                                                        anchors.leftMargin: 8
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "\uf060"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 14
                                                        color: recBackHover.containsMouse ? Colors.accent : Colors.muted

                                                        Behavior on color { ColorAnimation { duration: Motion.quick } }
                                                    }

                                                    Text {
                                                        anchors.left: recBack.right
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "Screen Recording"
                                                        font.pixelSize: 14
                                                        font.family: Look.boldFont
                                                        font.weight: Font.Bold
                                                        color: Colors.fg
                                                    }

                                                    MouseArea {
                                                        id: recBackHover
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: island.connView = ""
                                                    }
                                                }
                                                Rectangle {
                                                    visible: island.connView === "recording"
                                                    width: parent.width
                                                    height: 72
                                                    radius: Colors.cardRadius
                                                    color: Colors.card
                                                    border.width: 1
                                                    border.color: Colors.hairline

                                                    Rectangle {
                                                        id: recDot
                                                        x: 12
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        width: 10
                                                        height: 10
                                                        radius: 5
                                                        color: shell.recording ? Colors.danger : Colors.alpha(Colors.muted, "55")
                                                    }

                                                    Column {
                                                        anchors.left: recDot.right
                                                        anchors.leftMargin: 12
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        spacing: 2

                                                        Text {
                                                            text: shell.recording ? "Recording" : "Idle"
                                                            font.pixelSize: 14
                                                            font.family: Look.boldFont
                                                            font.weight: Font.Bold
                                                            color: shell.recording ? Colors.danger : Colors.muted
                                                        }

                                                        Text {
                                                            text: shell.fmtDuration(shell.recordSecs)
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 18
                                                            color: shell.recording ? Colors.fg : Colors.muted
                                                        }
                                                    }

                                                    Text {
                                                        anchors.right: parent.right
                                                        anchors.rightMargin: 12
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        width: parent.width - 90
                                                        horizontalAlignment: Text.AlignRight
                                                        text: shell.recordFile.length > 0 ? shell.recordFile.split("/").pop() : "Saves to ~/Videos"
                                                        elide: Text.ElideMiddle
                                                        font.pixelSize: 12
                                                        color: Colors.muted
                                                    }
                                                }
                                                Rectangle {
                                                    visible: island.connView === "recording" && !shell.recording
                                                    width: parent.width
                                                    height: 36
                                                    radius: Colors.cardRadius
                                                    color: shell.recordMic ? Colors.selected : Colors.card
                                                    border.width: 1
                                                    border.color: Colors.hairline

                                                    Text {
                                                        id: recMicIcon
                                                        x: 12
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "\uf130"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 15
                                                        color: shell.recordMic ? Colors.accentText : Colors.muted
                                                    }

                                                    Text {
                                                        anchors.left: recMicIcon.right
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "Microphone"
                                                        font.pixelSize: 14
                                                        color: shell.recordMic ? Colors.accentText : Colors.muted
                                                    }

                                                    Text {
                                                        anchors.right: parent.right
                                                        anchors.rightMargin: 12
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: shell.recordMic ? "On" : "Off"
                                                        font.pixelSize: 12
                                                        color: shell.recordMic ? Colors.accentText : Colors.muted
                                                    }

                                                    MouseArea {
                                                        anchors.fill: parent
                                                        onClicked: shell.recordMic = !shell.recordMic
                                                    }
                                                }
                                                Rectangle {
                                                    visible: island.connView === "recording"
                                                    width: parent.width
                                                    height: 40
                                                    radius: Colors.cardRadius
                                                    color: shell.recording ? Colors.danger : Colors.selected
                                                    border.width: 1
                                                    border.color: Colors.hairline

                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: shell.recording ? "\uf04d  Stop recording" : "\uf111  Start recording"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 14
                                                        color: shell.recording ? Colors.dangerText : Colors.accentText
                                                    }

                                                    MouseArea {
                                                        anchors.fill: parent
                                                        onClicked: shell.record(shell.recording ? "stop" : "start")
                                                    }
                                                }
                                                Rectangle {
                                                    visible: island.connView === "wifi"
                                                    width: parent.width
                                                    height: 32
                                                    radius: Colors.controlRadius
                                                    color: wifiBackHover.containsMouse ? Colors.card : "transparent"

                                                    Behavior on color { ColorAnimation { duration: Motion.quick } }

                                                    MouseArea {
                                                        id: wifiBackHover
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: {
                                                            island.connView = ""
                                                        }
                                                    }

                                                    Text {
                                                        id: wifiBack
                                                        anchors.left: parent.left
                                                        anchors.leftMargin: 8
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "\uf060"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 14
                                                        color: wifiBackHover.containsMouse ? Colors.accent : Colors.muted

                                                        Behavior on color { ColorAnimation { duration: Motion.quick } }
                                                    }

                                                    Text {
                                                        anchors.left: wifiBack.right
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "Wi-Fi"
                                                        font.pixelSize: 14
                                                        font.family: Look.boldFont
                                                        font.weight: Font.Bold
                                                        color: Colors.fg
                                                    }

                                                    Rectangle {
                                                        anchors.right: parent.right
                                                        anchors.rightMargin: 4
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        z: 1
                                                        width: wifiToggleLbl.implicitWidth + 16
                                                        height: 22
                                                        radius: Colors.cardRadius
                                                        color: shell.wifiOn ? Colors.selected : Colors.card
                                                        border.width: 1
                                                        border.color: Colors.hairline

                                                        Text {
                                                            id: wifiToggleLbl
                                                            anchors.centerIn: parent
                                                            text: shell.wifiOn ? "On" : "Off"
                                                            font.pixelSize: 12
                                                            font.family: Look.boldFont
                                                            font.weight: Font.Bold
                                                            color: shell.wifiOn ? Colors.accentText : Colors.muted
                                                        }

                                                        MouseArea {
                                                            anchors.fill: parent
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: shell.toggleWifiRadio()
                                                        }
                                                    }
                                                }

                                            Text {
                                                visible: island.connView === "wifi" && shell.wifiOn && shell.wifiNets.length > 0
                                                text: "Wi-Fi networks"
                                                color: Colors.fg
                                                font.pixelSize: 14
                                                font.family: Look.boldFont
                                                font.weight: Font.Bold
                                            }

                                                Column {
                                                    width: parent.width
                                                    spacing: 1
                                                    visible: island.connView === "wifi" && shell.wifiOn

                                                    Repeater {
                                                        model: shell.wifiOn ? shell.wifiNets : []

                                                        delegate: Rectangle {
                                                            required property var modelData
                                                            width: parent.width
                                                            height: 24
                                                            radius: Colors.controlRadius
                                                            color: wHover.containsMouse ? Colors.cardHover : "transparent"

                                                            Text {
                                                                id: wSig
                                                                x: 4
                                                                width: 52
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: modelData.signal
                                                                font.family: "Maple Mono NF"
                                                                font.pixelSize: 12
                                                                color: modelData.connected ? Colors.accent : Colors.muted
                                                            }

                                                            Text {
                                                                anchors.left: wSig.right
                                                                anchors.leftMargin: 4
                                                                anchors.right: wLock.left
                                                                anchors.rightMargin: 6
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: modelData.ssid
                                                                font.pixelSize: 12
                                                                color: modelData.connected ? Colors.fg : Colors.muted
                                                                elide: Text.ElideRight
                                                            }

                                                            Text {
                                                                id: wLock
                                                                anchors.right: wCheck.left
                                                                anchors.rightMargin: 6
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: modelData.secured ? "\uf023" : ""
                                                                font.family: "Maple Mono NF"
                                                                font.pixelSize: 12
                                                                color: Colors.muted
                                                            }

                                                            Text {
                                                                id: wCheck
                                                                anchors.right: parent.right
                                                                anchors.rightMargin: 6
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: modelData.connected ? "\uf00c" : ""
                                                                font.family: "Maple Mono NF"
                                                                font.pixelSize: 12
                                                                color: Colors.accent
                                                            }

                                                            MouseArea {
                                                                id: wHover
                                                                anchors.fill: parent
                                                                hoverEnabled: true
                                                                onClicked: {
                                                                    if (modelData.connected)
                                                                        shell.wifiDisconnect()
                                                                    else
                                                                        shell.wifiConnect(modelData.ssid)
                                                                }
                                                            }
                                                        }
                                                    }
                                                }

                                                Rectangle {
                                                    visible: island.connView === "bt"
                                                    width: parent.width
                                                    height: 32
                                                    radius: Colors.controlRadius
                                                    color: btBackHover.containsMouse ? Colors.card : "transparent"

                                                    Behavior on color { ColorAnimation { duration: Motion.quick } }

                                                    MouseArea {
                                                        id: btBackHover
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: island.connView = ""
                                                    }

                                                    Text {
                                                        id: btBack
                                                        anchors.left: parent.left
                                                        anchors.leftMargin: 8
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "\uf060"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 14
                                                        color: btBackHover.containsMouse ? Colors.accent : Colors.muted

                                                        Behavior on color { ColorAnimation { duration: Motion.quick } }
                                                    }

                                                    Text {
                                                        anchors.left: btBack.right
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "Bluetooth"
                                                        font.pixelSize: 14
                                                        font.family: Look.boldFont
                                                        font.weight: Font.Bold
                                                        color: Colors.fg
                                                    }

                                                    Rectangle {
                                                        anchors.right: parent.right
                                                        anchors.rightMargin: 4
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        z: 1
                                                        width: btToggleLbl.implicitWidth + 16
                                                        height: 22
                                                        radius: Colors.cardRadius
                                                        color: shell.btOn ? Colors.selected : Colors.card
                                                        border.width: 1
                                                        border.color: Colors.hairline

                                                        Text {
                                                            id: btToggleLbl
                                                            anchors.centerIn: parent
                                                            text: shell.btOn ? "On" : "Off"
                                                            font.pixelSize: 12
                                                            font.family: Look.boldFont
                                                            font.weight: Font.Bold
                                                            color: shell.btOn ? Colors.accentText : Colors.muted
                                                        }

                                                        MouseArea {
                                                            anchors.fill: parent
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: shell.toggleBtPower()
                                                        }
                                                    }
                                                }

                                                Text {
                                                    visible: island.connView === "bt" && shell.btOn && shell.btDevices.length > 0
                                                    text: "Bluetooth devices"
                                                    color: Colors.fg
                                                    font.pixelSize: 14
                                                    font.family: Look.boldFont
                                                    font.weight: Font.Bold
                                                }

                                                Column {
                                                    width: parent.width
                                                    spacing: 1
                                                    visible: island.connView === "bt" && shell.btOn

                                                    Repeater {
                                                        model: shell.btOn ? shell.btDevices : []

                                                        delegate: Rectangle {
                                                            required property var modelData
                                                            width: parent.width
                                                            height: 24
                                                            radius: Colors.controlRadius
                                                            color: bHover.containsMouse ? Colors.cardHover : "transparent"

                                                            Text {
                                                                id: bIcon
                                                                x: 4
                                                                width: 16
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: modelData.connected ? "\uf293" : "\uf294"
                                                                font.family: "Maple Mono NF"
                                                                font.pixelSize: 12
                                                                color: modelData.connected ? Colors.accent : Colors.muted
                                                            }

                                                            Text {
                                                                anchors.left: bIcon.right
                                                                anchors.leftMargin: 6
                                                                anchors.right: bState.left
                                                                anchors.rightMargin: 6
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: modelData.name
                                                                font.pixelSize: 12
                                                                color: modelData.connected ? Colors.fg : Colors.muted
                                                                elide: Text.ElideRight
                                                            }

                                                            Text {
                                                                id: bState
                                                                anchors.right: parent.right
                                                                anchors.rightMargin: 6
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: modelData.connected ? (modelData.battery >= 0 ? ("connected \u00b7 " + modelData.battery + "%") : "connected") : ""
                                                                font.pixelSize: 12
                                                                color: Colors.accent
                                                            }

                                                            MouseArea {
                                                                id: bHover
                                                                anchors.fill: parent
                                                                hoverEnabled: true
                                                                onClicked: shell.btToggleDevice(modelData.mac, modelData.connected)
                                                            }
                                                        }
                                                    }
                                                }

                                            }

                        Rectangle {
                            id: calendarTab
                            width: parent.width
                            height: calCard.implicitHeight + 16
                            radius: Colors.cardRadius
                            color: Colors.card
                            border.width: 1
                            border.color: Colors.hairline
                            visible: island.tab === "calendar"

                            Calendar {
                                id: calCard
                                x: 0
                                y: 8
                                width: parent.width
                            }
                        }
                        }

                Column {
                    id: rightCol
                    width: 304
                    spacing: 10

                    Item {
                        width: parent.width
                        height: 18

                        Text {
                            text: "Notifications"
                            color: Colors.fg
                            font.pixelSize: 14
                            font.family: Look.boldFont
                            font.weight: Font.Bold
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                        }

                        Row {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 8

                            Rectangle {
                                visible: ns.trackedNotifications.values.length > 0
                                width: Math.max(18, notifCountText.implicitWidth + 10)
                                height: 16
                                radius: Colors.controlRadius
                                color: Colors.selected
                                anchors.verticalCenter: parent.verticalCenter

                                Text {
                                    id: notifCountText
                                    anchors.centerIn: parent
                                    text: ns.trackedNotifications.values.length
                                    color: Colors.accentText
                                    font.pixelSize: 12
                                    font.family: Look.boldFont
                                    font.weight: Font.Bold
                                }
                            }

                            Text {
                                visible: ns.trackedNotifications.values.length > 0
                                text: "Clear"
                                color: clearHover.containsMouse ? Colors.fg : Colors.muted
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                anchors.verticalCenter: parent.verticalCenter

                                Behavior on color {
                                    ColorAnimation { duration: Motion.quick }
                                }

                                MouseArea {
                                    id: clearHover
                                    anchors.fill: parent
                                    anchors.margins: -4
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: island.clearAll()
                                }
                            }
                        }
                    }

                    Item {
                        id: notifViewport
                        width: parent.width
                        height: Math.min(Math.max(notifCol.implicitHeight, 120), island.panelMaxH - cols.y - 20 - 18 - 10)
                        readonly property bool scrollable: notifFlick.contentHeight > notifFlick.height
                        readonly property real maxScrollY: Math.max(0, notifFlick.contentHeight - notifFlick.height)
                        property real scrollTargetY: 0

                        NumberAnimation {
                            id: notifScrollAnim
                            target: notifFlick
                            property: "contentY"
                            duration: 110
                            easing.type: Easing.OutCubic
                        }

                        Flickable {
                            id: notifFlick
                            anchors.fill: parent
                            contentHeight: notifCol.implicitHeight
                            contentWidth: width
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            interactive: notifViewport.scrollable
                            flickDeceleration: 2400
                            maximumFlickVelocity: 3200

                            onContentHeightChanged: {
                                const maxY = Math.max(0, contentHeight - height)
                                if (contentY > maxY) {
                                    notifScrollAnim.stop()
                                    contentY = maxY
                                    notifViewport.scrollTargetY = maxY
                                }
                            }

                            onDragStarted: notifScrollAnim.stop()

                            WheelHandler {
                                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                                onWheel: (event) => {
                                    if (!notifViewport.scrollable)
                                        return
                                    const maxY = notifViewport.maxScrollY
                                    if (event.pixelDelta.y !== 0) {
                                        notifScrollAnim.stop()
                                        const nextY = Math.max(0, Math.min(maxY, notifFlick.contentY - event.pixelDelta.y * 1.6))
                                        notifFlick.contentY = nextY
                                        notifViewport.scrollTargetY = nextY
                                    } else if (event.angleDelta.y !== 0) {
                                        const baseY = notifScrollAnim.running ? notifViewport.scrollTargetY : notifFlick.contentY
                                        const step = (event.angleDelta.y / 120) * 110
                                        const nextY = Math.max(0, Math.min(maxY, baseY - step))
                                        notifViewport.scrollTargetY = nextY
                                        notifScrollAnim.stop()
                                        notifScrollAnim.from = notifFlick.contentY
                                        notifScrollAnim.to = nextY
                                        notifScrollAnim.start()
                                    }
                                    event.accepted = true
                                }
                            }

                            Column {
                                id: notifCol
                                width: notifFlick.width - (notifViewport.scrollable ? 10 : 0)
                                spacing: 8

                                Repeater {
                                    id: notifRepeater
                                    model: island.notifDisplayItems

                                    delegate: Item {
                                        id: ncardWrap
                                        required property var modelData
                                        readonly property var notif: modelData.notif
                                        readonly property bool stacked: modelData.isGroupHead
                                        readonly property bool expandedHead: modelData.isExpandedHead
                                        readonly property int stackCount: modelData.stackCount
                                        readonly property string groupKey: modelData.groupKey
                                        readonly property var groupItems: modelData.groupItems
                                        width: notifCol.width
                                        property real reveal: 1
                                        height: (ncard.height + (stacked ? 5 : 0)) * reveal
                                        opacity: reveal
                                        transform: Translate { x: (1 - ncardWrap.reveal) * 48 }

                                        NumberAnimation on reveal {
                                            id: ncardEnter
                                            running: false
                                            from: 0
                                            to: 1
                                            duration: Motion.panel
                                            easing.type: Easing.BezierSpline
                                            easing.bezierCurve: Motion.glide
                                        }

                                        Component.onCompleted: {
                                            if (!notif || island.shownNotifs[notif.id])
                                                return
                                            island.shownNotifs[notif.id] = true
                                            ncardEnter.start()
                                        }

                                        function vanish(delay) {
                                            ncard.vanish(delay)
                                        }

                                        /* subtle stacked-card peek underneath collapsed app groups */
                                        Rectangle {
                                            visible: ncardWrap.stacked && !ncard.vanishing
                                            x: 8
                                            y: ncard.height - 4
                                            width: parent.width - 16
                                            height: 8
                                            radius: Colors.controlRadius
                                            color: Colors.card
                                            border.width: 1
                                            border.color: Colors.hairline
                                        }

                                        Rectangle {
                                            id: ncard
                                            readonly property var notif: ncardWrap.notif
                                            readonly property var extraActions: notif ? notif.actions.filter(a => a.identifier !== "default") : []
                                            property bool vanishing: false
                                            property int vanishDelay: 0
                                            width: parent.width
                                            height: cardCol.implicitHeight + 18
                                            radius: Colors.cardRadius
                                            color: ncardHover.containsMouse ? Colors.cardHover : Colors.card
                                            border.width: 1
                                            border.color: Colors.hairline
                                            clip: true

                                            Behavior on color { ColorAnimation { duration: Motion.quick } }
                                            Behavior on border.color { ColorAnimation { duration: Motion.quick } }

                                            function vanish(delay) {
                                                vanishDelay = delay || 0
                                                if (vanishing)
                                                    return
                                                vanishing = true
                                                vanishSeq.start()
                                            }

                                            SequentialAnimation {
                                                id: vanishSeq
                                                PauseAnimation { duration: ncard.vanishDelay }

                                                ParallelAnimation {
                                                    NumberAnimation { target: ncard; property: "x"; to: ncard.width * 0.45; duration: 200; easing.type: Easing.OutCubic }
                                                    NumberAnimation { target: ncard; property: "opacity"; to: 0; duration: 200; easing.type: Easing.OutCubic }
                                                }

                                                NumberAnimation { target: ncard; property: "height"; to: 0; duration: 140; easing.type: Easing.OutCubic }

                                                ScriptAction {
                                                    script: {
                                                        if (ncardWrap.stacked) {
                                                            for (let i = 0; i < ncardWrap.groupItems.length; i++)
                                                                ncardWrap.groupItems[i].dismiss()
                                                        } else if (ncard.notif) {
                                                            ncard.notif.dismiss()
                                                        }
                                                    }
                                                }
                                            }

                                            MouseArea {
                                                id: ncardHover
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                                onClicked: (mouse) => {
                                                    if (!ncard.notif)
                                                        return
                                                    if (mouse.button === Qt.RightButton) {
                                                        ncard.vanish(0)
                                                        return
                                                    }
                                                    if (ncardWrap.stacked) {
                                                        island.toggleGroupExpanded(ncardWrap.groupKey)
                                                        return
                                                    }
                                                    shell.handleNotificationClick(ncard.notif)
                                                }
                                            }

                                            Column {
                                                id: cardCol
                                                readonly property string resolvedIcon: shell.resolveNotifIcon(ncard.notif)
                                                x: 10
                                                y: 9
                                                width: parent.width - 20
                                                spacing: 3

                                                Item {
                                                    width: parent.width
                                                    height: 16

                                                    Row {
                                                        anchors.left: parent.left
                                                        anchors.right: cardRightMeta.left
                                                        anchors.rightMargin: 6
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        spacing: 5

                                                        IconImage {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            width: 13
                                                            height: 13
                                                            implicitSize: 13
                                                            visible: cardCol.resolvedIcon.length > 0
                                                            source: cardCol.resolvedIcon
                                                        }

                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            width: parent.width - (cardCol.resolvedIcon.length > 0 ? 18 : 0)
                                                            text: ncard.notif ? ncard.notif.appName : ""
                                                            color: ncard.notif && ncard.notif.urgency === 2 ? Colors.danger : Colors.accent
                                                            font.pixelSize: 12
                                                            font.family: Look.boldFont
                                                            font.weight: Font.Bold
                                                            elide: Text.ElideRight
                                                        }
                                                    }

                                                    Row {
                                                        id: cardRightMeta
                                                        anchors.right: parent.right
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        spacing: 6

                                                        Rectangle {
                                                            visible: ncardWrap.stacked || ncardWrap.expandedHead
                                                            width: stackBadgeText.implicitWidth + 10
                                                            height: 15
                                                            radius: 7.5
                                                            color: Colors.selected
                                                            anchors.verticalCenter: parent.verticalCenter

                                                            Text {
                                                                id: stackBadgeText
                                                                anchors.centerIn: parent
                                                                text: ncardWrap.stacked ? ("+" + (ncardWrap.stackCount - 1) + " more") : "Collapse"
                                                                font.pixelSize: 12
                                                                font.family: Look.boldFont
                                                                font.weight: Font.Bold
                                                                color: Colors.accentText
                                                            }

                                                            MouseArea {
                                                                id: stackBadgeHover
                                                                anchors.fill: parent
                                                                anchors.margins: -3
                                                                hoverEnabled: true
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: island.toggleGroupExpanded(ncardWrap.groupKey)
                                                            }
                                                        }

                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: ncard.notif && shell.isAppMuted(ncard.notif.appName) ? "\uf1f6" : "\uf0f3"
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 12
                                                            color: (ncard.notif && shell.isAppMuted(ncard.notif.appName)) ? Colors.danger : (muteAppHover.containsMouse ? Colors.fg : Colors.alpha(Colors.muted, "99"))

                                                            MouseArea {
                                                                id: muteAppHover
                                                                anchors.fill: parent
                                                                anchors.margins: -4
                                                                hoverEnabled: true
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: {
                                                                    if (ncard.notif)
                                                                        shell.toggleAppMute(ncard.notif.appName)
                                                                }
                                                            }
                                                        }

                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: ncard.notif ? shell.fmtAge(ncard.notif.id, shell.nowTick) : ""
                                                            color: Colors.muted
                                                            font.pixelSize: 12
                                                            opacity: 0.8
                                                        }
                                                    }
                                                }

                                                Text {
                                                    text: ncard.notif ? ncard.notif.summary : ""
                                                    color: Colors.fg
                                                    font.pixelSize: 14
                                                    font.weight: Font.DemiBold
                                                    wrapMode: Text.Wrap
                                                    width: parent.width
                                                }

                                                Text {
                                                    visible: ncard.notif && ncard.notif.body.length > 0
                                                    text: ncard.notif ? ncard.notif.body : ""
                                                    color: Colors.muted
                                                    font.pixelSize: 12
                                                    lineHeight: 1.18
                                                    wrapMode: Text.Wrap
                                                    width: parent.width
                                                }

                                                Row {
                                                    visible: ncard.extraActions.length > 0 && !ncardWrap.stacked
                                                    width: parent.width
                                                    topPadding: 3
                                                    spacing: 6

                                                    Repeater {
                                                        model: ncard.extraActions

                                                        delegate: Rectangle {
                                                            required property var modelData
                                                            width: actionLabel.implicitWidth + 16
                                                            height: 22
                                                            radius: Colors.controlRadius
                                                            color: actionHover.containsMouse ? Colors.cardHover : Colors.card
                                                            border.width: 1
                                                            border.color: Colors.hairline

                                                            Behavior on color { ColorAnimation { duration: Motion.quick } }

                                                            Text {
                                                                id: actionLabel
                                                                anchors.centerIn: parent
                                                                text: modelData.text
                                                                color: actionHover.containsMouse ? Colors.accent : Colors.fg
                                                                font.pixelSize: 12
                                                            }

                                                            MouseArea {
                                                                id: actionHover
                                                                anchors.fill: parent
                                                                hoverEnabled: true
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: modelData.invoke()
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                Item {
                                    visible: ns.trackedNotifications.values.length === 0
                                    width: notifCol.width
                                    height: 112

                                    Column {
                                        anchors.centerIn: parent
                                        spacing: 6

                                        Text {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            text: "\uf1f6"
                                            font.family: "Maple Mono NF"
                                            font.pixelSize: 18
                                            color: Colors.alpha(Colors.muted, "77")
                                        }

                                        Text {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            text: "No notifications"
                                            color: Colors.muted
                                            font.pixelSize: 14
                                        }
                                    }
                                }
                            }
                        }

                        /* Scrollbar lives outside Flickable so it stays pinned to
                           the viewport instead of scrolling away with contentItem */
                        Rectangle {
                            id: notifScrollTrack
                            visible: notifViewport.scrollable
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            anchors.right: parent.right
                            width: 4
                            radius: 2
                            color: Colors.card

                            readonly property real thumbH: Math.max(24, (notifFlick.height / Math.max(1, notifFlick.contentHeight)) * height)
                            readonly property real scrollRatio: notifViewport.maxScrollY > 0 ? Math.max(0, Math.min(1, notifFlick.contentY / notifViewport.maxScrollY)) : 0

                            Rectangle {
                                id: notifScrollThumb
                                width: parent.width
                                height: notifScrollTrack.thumbH
                                y: notifScrollTrack.scrollRatio * (notifScrollTrack.height - height)
                                radius: 2
                                color: (notifScrollMouse.containsMouse || notifScrollMouse.pressed) ? Colors.alpha(Colors.accent, "aa") : Colors.alpha(Colors.fg, "3d")

                                Behavior on color {
                                    ColorAnimation { duration: Motion.quick }
                                }
                            }

                            MouseArea {
                                id: notifScrollMouse
                                anchors.fill: parent
                                anchors.leftMargin: -4
                                anchors.rightMargin: -2
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor

                                function jumpTo(my) {
                                    const trackRange = Math.max(1, notifScrollTrack.height - notifScrollTrack.thumbH)
                                    const ratio = Math.max(0, Math.min(1, (my - notifScrollTrack.thumbH / 2) / trackRange))
                                    notifScrollAnim.stop()
                                    const nextY = ratio * notifViewport.maxScrollY
                                    notifFlick.contentY = nextY
                                    notifViewport.scrollTargetY = nextY
                                }

                                onPressed: (mouse) => jumpTo(mouse.y)
                                onPositionChanged: (mouse) => {
                                    if (pressed)
                                        jumpTo(mouse.y)
                                }
                            }
                        }
                    }
                }
            }
        }

            Rectangle {
                id: workspaceBg
                x: Look.gap
                y: shell.barInset
                width: wsPill.width > 0 ? wsPill.width + 8 : 0
                height: Colors.barHeight
                radius: height / 2
                color: shell.floatingBar ? Colors.bg : "transparent"
            }

            Workspaces {
                id: wsPill
                anchors.centerIn: workspaceBg
                list: mainWs ? mainWs.list : []
                windows: shell.niriWindows
                onPicked: (idx) => shell.focusWorkspace(idx)

                WheelHandler {
                    id: workspaceWheel
                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                    // one workspace for each whole notch, however finely the
                    // wheel reports it
                    property real turned: 0
                    property Timer forget: Timer {
                        interval: 400
                        onTriggered: workspaceWheel.turned = 0
                    }

                    onWheel: (event) => {
                        turned += event.angleDelta.y
                        const notches = Math.trunc(turned / 120)
                        turned -= notches * 120
                        for (let i = 0; i < Math.abs(notches); i++)
                            shell.stepWorkspace(notches < 0)
                        forget.restart()
                        event.accepted = true
                    }
                }
            }

        Rectangle {
            id: trayPill
            anchors.right: battery.left
            anchors.rightMargin: shell.barInset
            y: shell.barInset
            width: trayOpen ? (trayMenuHandle !== null ? 290 : 230) : Colors.barHeight
            height: trayOpen ? (trayCol.implicitHeight + 20) : Colors.barHeight
            radius: trayOpen ? Colors.cardRadius : Colors.barHeight / 2
            topLeftRadius: shell.floatingBar ? radius : 0
            topRightRadius: shell.floatingBar ? radius : 0
                color: Colors.bg
            border.width: 1
            border.color: Colors.hairline
            clip: true

            Behavior on width {
                NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: trayOpen ? Motion.swell : Motion.glide }
            }

            Behavior on height {
                NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: trayOpen ? Motion.swell : Motion.glide }
            }

            Behavior on radius {
                NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: trayOpen ? Motion.swell : Motion.glide }
            }

            HoverHandler {
                id: trayMenuHover
                enabled: trayOpen
                onHoveredChanged: {
                    if (hovered)
                        trayLeaveTimer.stop()
                    else if (trayOpen)
                        trayLeaveTimer.restart()
                }
            }

            Timer {
                id: trayLeaveTimer
                interval: 350
                onTriggered: {
                    if (!trayMenuHover.hovered && trayOpen)
                        trayClose()
                }
            }

            MouseArea {
                anchors.fill: parent
                enabled: trayOpen
                onClicked: trayClose()
            }

                Rectangle {
                    anchors.centerIn: parent
                    width: Colors.barHeight - 6
                    height: width
                    radius: width / 2
                    color: trayHover.containsMouse && trayHover.enabled ? Colors.card : "transparent"
                    Behavior on color { ColorAnimation { duration: Motion.quick } }
                }

            Text {
                id: trayChevron
                anchors.fill: parent
                text: "\uf078"
                font.family: "Maple Mono NF"
                font.pixelSize: 14
                color: trayHover.containsMouse ? Colors.fg : Colors.accent
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                rightPadding: 2
                bottomPadding: 2
                visible: !trayOpen

                Behavior on color {
                    ColorAnimation { duration: Motion.quick }
                }
            }

            MouseArea {
                id: trayHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                enabled: !trayOpen
                onClicked: {
                    island.expanded = false
                    island.powerOpen = false
                    island.trayMenuHandle = null
                    island.trayMenuStack = []
                    trayOpen = true
                }
            }

            Column {
                id: trayCol
                x: 10
                y: 10
                width: parent.width - 20
                spacing: 2
                visible: trayOpen
                opacity: trayOpen ? 1 : 0

                Behavior on opacity {
                    NumberAnimation { duration: Motion.fade }
                }

                Rectangle {
                    visible: island.trayMenuHandle !== null
                    width: parent.width
                    height: 34
                    radius: Colors.controlRadius
                    color: trayMenuBackHover.containsMouse ? Colors.card : "transparent"

                    Behavior on color { ColorAnimation { duration: Motion.quick } }

                    Text {
                        id: trayMenuBack
                        anchors.left: parent.left
                        anchors.leftMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: "\uf060"
                        font.family: "Maple Mono NF"
                        font.pixelSize: 14
                        color: trayMenuBackHover.containsMouse ? Colors.accent : Colors.muted

                        Behavior on color { ColorAnimation { duration: Motion.quick } }
                    }

                    Text {
                        anchors.left: trayMenuBack.right
                        anchors.leftMargin: 10
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: island.trayMenuTitle
                        font.pixelSize: 12
                        font.family: Look.boldFont
                        font.weight: Font.Bold
                        color: Colors.fg
                        elide: Text.ElideRight
                    }

                    MouseArea {
                        id: trayMenuBackHover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: island.trayMenuBack()
                    }
                }

                QsMenuOpener {
                    id: trayOpener
                    menu: island.trayMenuHandle
                }

                Repeater {
                    model: island.trayMenuHandle !== null ? trayOpener.children : []

                    delegate: Rectangle {
                        required property var modelData
                        width: parent.width
                        height: modelData.isSeparator ? 9 : 32
                        radius: Colors.controlRadius
                        color: !modelData.isSeparator && tEntryHover.containsMouse ? Colors.cardHover : "transparent"

                        Rectangle {
                            visible: modelData.isSeparator
                            x: 4
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - 8
                            height: 1
                            color: Colors.hairline
                        }

                        Text {
                            visible: !modelData.isSeparator
                            anchors.left: parent.left
                            anchors.leftMargin: 8
                            anchors.right: parent.right
                            anchors.rightMargin: 16
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.text
                            font.pixelSize: 12
                            color: !modelData.enabled ? Colors.alpha(Colors.muted, "66") : (tEntryHover.containsMouse ? Colors.fg : Colors.muted)
                            elide: Text.ElideRight
                        }

                        Text {
                            visible: !modelData.isSeparator && modelData.hasChildren
                            anchors.right: parent.right
                            anchors.rightMargin: 4
                            anchors.verticalCenter: parent.verticalCenter
                            text: "\uf054"
                            font.family: "Maple Mono NF"
                            font.pixelSize: 12
                            color: Colors.muted
                        }

                        MouseArea {
                            id: tEntryHover
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: !modelData.isSeparator && modelData.enabled
                            onClicked: {
                                if (modelData.hasChildren) {
                                    island.trayMenuDrill(modelData)
                                } else {
                                    modelData.triggered()
                                    island.trayClose()
                                }
                            }
                        }
                    }
                }

                Text {
                    visible: island.trayMenuHandle === null && SystemTray.items.values.length === 0
                    width: parent.width
                    height: 26
                    leftPadding: 8
                    verticalAlignment: Text.AlignVCenter
                    text: "No background apps"
                    font.pixelSize: 14
                    color: Colors.muted
                }

                Repeater {
                    model: island.trayMenuHandle === null ? SystemTray.items : []

                    delegate: Rectangle {
                        required property var modelData
                        width: parent.width
                        height: 26
                        radius: Colors.controlRadius
                        color: tinHover.containsMouse ? Colors.cardHover : "transparent"

                        Image {
                            id: tinIcon
                            x: 12
                            width: 18
                            height: 18
                            anchors.verticalCenter: parent.verticalCenter
                            source: modelData.icon
                            sourceSize: Qt.size(36, 36)
                            smooth: true
                        }

                        Text {
                            anchors.left: tinIcon.right
                            anchors.leftMargin: 8
                            anchors.right: parent.right
                            anchors.rightMargin: 6
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.title.length > 0 ? modelData.title : modelData.id
                            font.pixelSize: 14
                            color: tinHover.containsMouse ? Colors.fg : Colors.muted
                            elide: Text.ElideRight
                        }

                        MouseArea {
                            id: tinHover
                            anchors.fill: parent
                            hoverEnabled: true
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            onClicked: (mouse) => {
                                if (modelData.hasMenu) {
                                    island.trayMenuOpen(modelData)
                                } else if (mouse.button === Qt.RightButton) {
                                    modelData.secondaryActivate()
                                    island.trayClose()
                                } else {
                                    modelData.activate()
                                    island.trayClose()
                                }
                            }
                        }
                    }
                }
            }
        }

        Rectangle {
            anchors.fill: battery
            visible: shell.floatingBar && battery.present
            radius: height / 2
            color: Colors.bg
        }

        Battery {
            id: battery
            anchors.right: powerPill.left
            anchors.rightMargin: battery.present ? shell.barInset : 0
            y: shell.barInset
        }

        Rectangle {
                        id: powerPill
                        property string confirmLabel: ""
                        anchors.right: parent.right
                        anchors.rightMargin: powerOpen && !shell.floatingBar ? 0 : Look.gap
                        Behavior on anchors.rightMargin { NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.glide } }
                        y: shell.barInset
                        width: powerOpen ? (confirmLabel.length > 0 ? 236 : 190) : Colors.barHeight
                        height: powerOpen ? (powerCol.implicitHeight + 20) : Colors.barHeight
                        radius: powerOpen ? Colors.cardRadius : Colors.barHeight / 2
                        topLeftRadius: shell.floatingBar ? radius : 0
                        topRightRadius: shell.floatingBar ? radius : 0
                        bottomRightRadius: shell.floatingBar ? radius : 0
                color: Colors.bg
                        border.width: 1
                        border.color: Colors.hairline
                        clip: true

                        Timer {
                            id: powerConfirmTimer
                            interval: 3000
                            onTriggered: powerPill.confirmLabel = ""
                        }

                        HoverHandler {
                            id: powerMenuHover
                            enabled: powerOpen
                            onHoveredChanged: {
                                if (hovered)
                                    powerLeaveTimer.stop()
                                else if (powerOpen)
                                    powerLeaveTimer.restart()
                            }
                        }

                        Timer {
                            id: powerLeaveTimer
                            interval: 350
                            onTriggered: {
                                if (!powerMenuHover.hovered && powerOpen) {
                                    powerPill.confirmLabel = ""
                                    powerOpen = false
                                }
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            enabled: powerOpen
                            onClicked: {
                                powerPill.confirmLabel = ""
                                powerOpen = false
                            }
                        }

            Behavior on width {
                NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: powerOpen ? Motion.swell : Motion.glide }
            }

            Behavior on height {
                NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: powerOpen ? Motion.swell : Motion.glide }
            }

            Behavior on radius {
                NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: powerOpen ? Motion.swell : Motion.glide }
            }

                Rectangle {
                    anchors.centerIn: parent
                    width: Colors.barHeight - 6
                    height: width
                    radius: width / 2
                    color: powerHover.containsMouse && powerHover.enabled ? Colors.card : "transparent"
                    Behavior on color { ColorAnimation { duration: Motion.quick } }
                }

            Text {
                id: powerIcon
                anchors.fill: parent
                text: "\uf011"
                font.family: "Maple Mono NF"
                font.pixelSize: 14
                color: powerHover.containsMouse ? Colors.danger : Colors.accent
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                rightPadding: 4
                visible: !powerOpen

                Behavior on color {
                    ColorAnimation { duration: Motion.quick }
                }
            }

            MouseArea {
                id: powerHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                enabled: !powerOpen
                onClicked: {
                    island.expanded = false
                    trayOpen = false
                    powerOpen = true
                }
            }

            Column {
                id: powerCol
                x: 10
                y: 10
                width: parent.width - 20
                spacing: 2
                visible: powerOpen
                opacity: powerOpen ? 1 : 0

                Behavior on opacity {
                    NumberAnimation { duration: Motion.fade }
                }

                Repeater {
                    model: [
                        { icon: "\uf023", label: "Lock", confirm: false, cmd: ["vitrina-lock"] },
                        { icon: "\uf2f5", label: "Log out", confirm: true, cmd: ["niri", "msg", "action", "quit", "--skip-confirmation"] },
                        { icon: "\uf186", label: "Sleep", confirm: false, cmd: ["vitrina-lock-suspend"] },
                        { icon: "\uf021", label: "Restart", confirm: true, cmd: ["systemctl", "reboot"] },
                        { icon: "\uf011", label: "Shut down", confirm: true, cmd: ["systemctl", "poweroff"] }
                    ]

                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool armed: powerPill.confirmLabel === modelData.label
                        width: parent.width
                        height: 40
                        radius: Colors.controlRadius
                        color: armed ? Colors.danger : (pRowHover.containsMouse ? Colors.cardHover : "transparent")

                        Behavior on color {
                            ColorAnimation { duration: Motion.quick }
                        }

                        Text {
                            id: pIcon
                            x: 14
                            width: 16
                            horizontalAlignment: Text.AlignHCenter
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.icon
                            font.family: "Maple Mono NF"
                            font.pixelSize: 16
                            color: armed ? Colors.dangerText : Colors.accent
                        }

                        Text {
                            anchors.left: pIcon.right
                            anchors.leftMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            text: armed ? ("Confirm " + modelData.label + "?") : modelData.label
                            font.pixelSize: 14
                            font.family: Look.boldFont
                            font.weight: Font.Bold
                            color: armed ? Colors.dangerText : Colors.fg

                            Behavior on color {
                                ColorAnimation { duration: Motion.quick }
                            }
                        }

                        MouseArea {
                            id: pRowHover
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (modelData.confirm && powerPill.confirmLabel !== modelData.label) {
                                    powerPill.confirmLabel = modelData.label
                                    powerConfirmTimer.restart()
                                    return
                                }
                                powerPill.confirmLabel = ""
                                powerConfirmTimer.stop()
                                powerOpen = false
                                shell.runPower(modelData.cmd)
                            }
                        }
                    }
                }
            }
        }
    }
    }

    /* reserves the bar and its inset for tiled windows: the island's own
       window draws the bar but ignores exclusive zones */
    Variants {
        model: Quickshell.screens.filter(s => s === shell.mainScreen)

        PanelWindow {
            required property var modelData
            screen: modelData
            anchors {
                top: true
                left: true
                right: true
            }
            implicitHeight: shell.barReservation
            exclusiveZone: shell.barReservation
            color: "transparent"
            mask: Region {}
        }
    }

    /* the screen's lower corners, rounded */
    Variants {
        model: Quickshell.screens.filter(s => s === shell.mainScreen)

        PanelWindow {
            required property var modelData
            screen: modelData
            anchors {
                bottom: true
                left: true
                right: true
            }
            implicitHeight: Colors.frameRadius
            exclusiveZone: -1
            color: "transparent"
            mask: Region {}

            Fillet {
                atLeft: true
                atBottom: true
                size: Colors.frameRadius
            }

            Fillet {
                atBottom: true
                x: parent.width - size
                size: Colors.frameRadius
            }
        }
    }

    Variants {
        model: sideScreens

        PanelWindow {
            id: wsFlash
            required property var modelData
            screen: modelData
            anchors {
                top: true
                left: true
            }
            implicitWidth: 420
            implicitHeight: 72
            exclusiveZone: -1
            color: "transparent"
            mask: Region {}

            property bool flash: false

            readonly property real changedAt: {
                const st = wsByOutput[wsFlash.modelData.name]
                return st ? st.changedAt : 0
            }

            onChangedAtChanged: {
                flash = true
                hideTimer.restart()
            }

            Timer {
                id: hideTimer
                interval: 1600
                onTriggered: wsFlash.flash = false
            }

            Rectangle {
                id: flashPill
                x: Colors.panelRadius
                width: flashRow.width + 20
                height: flash ? Colors.barHeight + 4 : 0
                radius: Math.min(20, height / 2)
                topLeftRadius: 0
                topRightRadius: 0
                color: Colors.bg
                clip: true
                visible: height > 0.5

                Behavior on height {
                    NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: flash ? Motion.swell : Motion.glide }
                }

                Workspaces {
                    id: flashRow
                    x: 10
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 8
                    interactive: false
                    list: wsByOutput[wsFlash.modelData.name] ? wsByOutput[wsFlash.modelData.name].list : []
                    windows: shell.niriWindows
                }
            }

            Fillet {
                anchors.right: flashPill.left
                size: Math.min(20, flashPill.height)
            }

            Fillet {
                atLeft: true
                anchors.left: flashPill.right
                size: Math.min(20, flashPill.height)
            }
        }
    }

    Variants {
        model: Quickshell.screens.filter(s => s === shell.mainScreen)

        PanelWindow {
            id: osdWin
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
            mask: Region {
                item: shell.osdVisible ? osdPill : osdHidden
            }

            Item {
                id: osdHidden
                width: 0
                height: 0
            }

            Rectangle {
                id: osdPill
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                width: shell.osdKind === "toggle" ? Math.max(200, osdToggleRow.implicitWidth + 60) : 360
                height: shell.osdVisible ? 64 : 0
                radius: Math.min(Colors.panelRadius, height / 2)
                bottomLeftRadius: 0
                bottomRightRadius: 0
                clip: true
                color: Colors.bg
                border.width: 1
                border.color: Colors.hairline
                visible: height > 0.5

                Behavior on height {
                    NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: shell.osdVisible ? Motion.swell : Motion.glide }
                }

                Behavior on width {
                    NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.swell }
                }

                Row {
                    id: osdToggleRow
                    visible: shell.osdKind === "toggle"
                    anchors.centerIn: parent
                    spacing: 12

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 22
                        horizontalAlignment: Text.AlignHCenter
                        text: shell.osdIcon
                        font.family: "Maple Mono NF"
                        font.pixelSize: 18
                        color: shell.osdMuted ? Colors.muted : Colors.accent
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: shell.osdLabel
                        font.pixelSize: 14
                        font.family: Look.boldFont
                        font.weight: Font.Bold
                        color: shell.osdMuted ? Colors.muted : Colors.fg
                    }
                }

                Row {
                    visible: shell.osdKind !== "toggle"
                    anchors.centerIn: parent
                    spacing: 12

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 28
                        horizontalAlignment: Text.AlignHCenter
                        text: shell.osdKind === "bright" ? "\uf185" : (shell.osdMuted ? "\uf026" : (shell.osdValue > 0.5 ? "\uf028" : "\uf027"))
                        font.family: "Maple Mono NF"
                        font.pixelSize: 24
                        color: shell.osdKind === "bright" ? Colors.accent : (shell.osdMuted ? Colors.muted : Colors.accent)
                    }

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 200
                        height: 14
                        radius: 7
                        color: Colors.alpha(Colors.muted, "40")

                        Rectangle {
                            width: Math.round(parent.width * (shell.osdMuted ? 0 : shell.osdValue))
                            height: parent.height
                            radius: 7
                            color: shell.osdKind === "bright" || !shell.osdMuted ? Colors.accent : Colors.muted

                            Behavior on width {
                                NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.glide }
                            }
                        }
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 50
                        text: shell.osdMuted ? "Muted" : Math.round(shell.osdValue * 100) + "%"
                        font.pixelSize: 17
                        font.family: Look.boldFont
                        font.weight: Font.Black
                        color: shell.osdMuted ? Colors.muted : Colors.fg
                    }
                }
            }

            Fillet {
                atBottom: true
                anchors.right: osdPill.left
                anchors.bottom: parent.bottom
                size: Math.min(Colors.panelRadius, osdPill.height)
            }

            Fillet {
                atLeft: true
                atBottom: true
                anchors.left: osdPill.right
                anchors.bottom: parent.bottom
                size: Math.min(Colors.panelRadius, osdPill.height)
            }
        }
    }

    Variants {
        model: Quickshell.screens.filter(s => s === shell.mainScreen)

        PanelWindow {
            id: hotkeyWin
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
            WlrLayershell.keyboardFocus: shell.hotkeysVisible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
            mask: Region {
                item: shell.hotkeysVisible ? hotkeyDim : hotkeyHidden
            }

            Item {
                id: hotkeyHidden
                width: 0
                height: 0
            }

            Rectangle {
                id: hotkeyDim
                anchors.fill: parent
                color: Colors.alpha(Colors.bg, "55")
                opacity: shell.hotkeysVisible ? 1 : 0
                visible: opacity > 0.01
                focus: shell.hotkeysVisible

                Behavior on opacity {
                    NumberAnimation { duration: Motion.fade }
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: hideHotkeys.running = true
                }

                Keys.onEscapePressed: hideHotkeys.running = true

                Keys.onPressed: (event) => {
                    if (event.key === Qt.Key_Tab) {
                        const count = hotkeyCard.tabs.length;
                        const step = (event.modifiers & Qt.ShiftModifier) ? -1 : 1;
                        const next = (hotkeyCard.tabIndex + step + count) % count;
                        hotkeyCard.tab = hotkeyCard.tabs[next].id;
                        event.accepted = true;
                    }
                }

                Rectangle {
                    id: hotkeyCard
                    anchors.centerIn: parent
                    width: Math.min(modelData.width - 80, Math.max(hotkeyRow.implicitWidth, hotkeyHeader.implicitWidth) + 48)
                    height: Math.min(modelData.height - 120, hotkeyContent.implicitHeight + 44)
                    radius: Colors.panelRadius
                    color: Colors.bg
                    border.width: 1
                    border.color: Colors.hairline
                    scale: shell.hotkeysVisible ? 1 : 0.96

                    Behavior on scale {
                        NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.swell }
                    }

                    property string tab: "apps"
                    readonly property var tabs: [
                        { "id": "apps", "label": "Apps" },
                        { "id": "windows", "label": "Windows" },
                        { "id": "workspaces", "label": "Workspaces" },
                        { "id": "system", "label": "System" }
                    ]
                    readonly property int tabIndex: {
                        for (let i = 0; i < tabs.length; i++)
                            if (tabs[i].id === tab) return i;
                        return 0;
                    }

                    Column {
                        id: hotkeyContent
                        x: 24
                        y: 22
                        width: parent.width - 48
                        spacing: 16

                        Row {
                            id: hotkeyHeader
                            spacing: 16

                            Text {
                                text: "Shortcuts"
                                font.pixelSize: 15
                                font.family: Look.boldFont
                                font.weight: Font.Bold
                                color: Colors.fg
                                anchors.verticalCenter: parent.verticalCenter
                            }

                            Rectangle {
                                id: hkTabBar
                                width: hkTabRow.implicitWidth + 6
                                height: 28
                                radius: Colors.cardRadius
                                color: Colors.card
                                border.width: 1
                                border.color: Colors.hairline
                                anchors.verticalCenter: parent.verticalCenter

                                Rectangle {
                                    id: hkTabPill
                                    height: 22
                                    radius: Colors.controlRadius
                                    y: 3
                                    width: hkTabRepeater.count > 0 && hkTabRepeater.itemAt(hotkeyCard.tabIndex) ? hkTabRepeater.itemAt(hotkeyCard.tabIndex).width : 0
                                    x: hkTabRepeater.count > 0 && hkTabRepeater.itemAt(hotkeyCard.tabIndex) ? hkTabRepeater.itemAt(hotkeyCard.tabIndex).x + 3 : 0
                                    color: Colors.selected
                                    border.width: 1
                                    border.color: Colors.hairline
                                    Behavior on x { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.glide } }
                                    Behavior on width { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.glide } }
                                }

                                Row {
                                    id: hkTabRow
                                    anchors.centerIn: parent
                                    spacing: 0

                                    Repeater {
                                        id: hkTabRepeater
                                        model: hotkeyCard.tabs

                                        Item {
                                            required property var modelData
                                            required property int index
                                            width: tabLabel.implicitWidth + 24
                                            height: 22

                                            MouseArea {
                                                id: hkTabHover
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: hotkeyCard.tab = modelData.id
                                            }

                                            Text {
                                                id: tabLabel
                                                anchors.centerIn: parent
                                                text: modelData.label
                                                font.pixelSize: 12
                                                font.family: Look.boldFont
                                                font.weight: Font.Bold
                                                font.capitalization: Font.Capitalize
                                                color: hotkeyCard.tab === modelData.id ? Colors.accentText : (hkTabHover.containsMouse ? Colors.fg : Colors.muted)

                                                Behavior on color {
                                                    ColorAnimation { duration: Motion.quick }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        Row {
                            id: hotkeyRow
                            spacing: 32

                            Repeater {
                                model: shell.hotkeyGroups.filter(function(g) { return g.name === hotkeyCard.tab; })

                                Column {
                                    required property var modelData
                                    spacing: 10

                                    Repeater {
                                        model: modelData.items

                                        Row {
                                            required property var modelData
                                            spacing: 12

                                            Rectangle {
                                                radius: Colors.controlRadius
                                                color: Colors.cardHover
                                                border.width: 1
                                                border.color: Colors.hairline
                                                width: keyText.implicitWidth + 18
                                                height: 24
                                                anchors.verticalCenter: parent.verticalCenter

                                                Text {
                                                    id: keyText
                                                    anchors.centerIn: parent
                                                    text: modelData.key
                                                    font.family: "Maple Mono NF"
                                                    font.pixelSize: 14
                                                    color: Colors.fg
                                                }
                                            }

                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: modelData.label
                                                font.pixelSize: 14
                                                color: Colors.fg
                                                opacity: 0.85
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        Text {
                            text: "Tab to switch  \u00b7  Esc to close"
                            font.pixelSize: 12
                            color: Colors.muted
                            opacity: 0.8
                        }
                    }
                }
            }
        }
    }

    /* Like the hotkey overlay, keep the surface ready and release both input
       regions when closed. Wrapping it in Variants lets Quickshell recreate the
       layer surface after a monitor disconnects and reconnects. */
    Variants {
        model: {
            const target = Quickshell.screens.includes(shell.launcherScreen)
                ? shell.launcherScreen
                : shell.mainScreen
            return target ? [target] : []
        }

        PanelWindow {
            id: launcherWin
            required property var modelData
            readonly property bool opened: shell.launcherOpen && shell.launcherScreen === modelData
            readonly property int dropY: Bar.floating || screen === shell.mainScreen ? Bar.top : 0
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
            WlrLayershell.keyboardFocus: opened ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
            mask: Region {
                item: launcherWin.opened ? outsideArea : null
            }

            /* click anywhere outside the panel to dismiss */
            MouseArea {
                id: outsideArea
                anchors.fill: parent
                onClicked: shell.closeLauncher()
            }

            Item {
                /* keeps the shadow off the bar */
                y: launcherWin.dropY
                width: parent.width
                height: parent.height - y
                clip: true

                RectangularShadow {
                    x: launcherPanel.x
                    width: launcherPanel.width
                    height: launcherPanel.height
                    radius: launcherPanel.radius
                    offset.y: 10
                    blur: 44
                    color: "#80000000"
                    opacity: launcherPanel.shown ? 1 : 0
                    visible: opacity > 0.01

                    Behavior on opacity {
                        id: shadowFade
                        NumberAnimation { duration: shadowFade.targetValue > 0 ? Motion.panel : Motion.launcherClose }
                    }
                }
            }

            Rectangle {
                id: launcherPanel
                readonly property bool shown: launcherWin.opened && !shell.launcherClosing
                readonly property int openWidth: 740
                /* 160px header/margins + 6 * 60px rows - 3px trailing spacing = 517px
                   so 6 complete rows fit cleanly with zero sliced text at the bottom edge */
                readonly property int openHeight: Math.min(517, launcherWin.height - 100)

                x: (launcherWin.width - launcherPanel.width) / 2
                y: launcherWin.dropY
                width: shown ? openWidth : (Bar.floating ? Bar.pillWidth : openWidth * 0.8)
                height: shown ? openHeight : Bar.shutHeight
                // shut it covers the clock pill, so it fades to hand it back
                opacity: !Bar.floating || shown ? 1 : 0
                Behavior on opacity {
                    id: panelFade
                    NumberAnimation { duration: panelFade.targetValue > 0 ? Motion.launcherSearch : Motion.launcherClose; easing.type: Easing.InCubic }
                }
                radius: Math.min(Colors.panelRadius, height / 2)
                topLeftRadius: Bar.floating ? radius : 0
                topRightRadius: Bar.floating ? radius : 0
                visible: height > 0.5 && opacity > 0.01
                color: Colors.bg
                border.width: 1
                border.color: Colors.hairline
                clip: true

                Behavior on width {
                    id: panelWidth
                    NumberAnimation { duration: panelWidth.targetValue === launcherPanel.openWidth ? Motion.launcherSearch : Motion.launcherClose; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.glide }
                }

                Behavior on height {
                    id: panelHeight
                    NumberAnimation { duration: panelHeight.targetValue > Bar.shutHeight ? Motion.panel : Motion.launcherClose; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.glide }
                }

                /* swallow clicks inside the panel so they don't fall
                   through to the dismiss handler */
                MouseArea {
                    anchors.fill: parent
                }

                Launcher {
                    /* keep the content at its open size and screen-centred
                       while the panel animates, so it is masked rather than
                       reflowed into a scrambled pile during the close */
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 0
                    width: launcherPanel.openWidth
                    height: launcherPanel.openHeight
                    host: shell
                    shown: launcherPanel.shown
                }
            }

            Fillet {
                anchors.right: launcherPanel.left
                y: launcherWin.dropY
                size: Bar.floating ? 0 : Math.min(Colors.panelRadius, launcherPanel.height)
            }

            Fillet {
                atLeft: true
                anchors.left: launcherPanel.right
                y: launcherWin.dropY
                size: Bar.floating ? 0 : Math.min(Colors.panelRadius, launcherPanel.height)
            }
        }
    }
}
