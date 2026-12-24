import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell.Widgets
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications
import Quickshell.Services.SystemTray
import Quickshell.Wayland
import "."

ShellRoot {
    id: shell

    readonly property string runtimeDir: Quickshell.env("XDG_RUNTIME_DIR") || "/run/user/1000"
    readonly property string niriSockInit: "NIRI_SOCKET=${NIRI_SOCKET:-$(ls \"${XDG_RUNTIME_DIR:-/run/user/$(id -u)}\"/niri*.sock 2>/dev/null | head -1)}"

    readonly property var mainScreen: Quickshell.screens.find(s => s.name === Quickshell.env("FROGIX_MAIN_SCREEN")) ?? Quickshell.primaryScreen
    readonly property var sideScreens: Quickshell.screens.filter(s => s !== shell.mainScreen)
    readonly property var mainWs: wsByOutput[Quickshell.env("FROGIX_MAIN_SCREEN")] ?? null

    property var wsByOutput: ({})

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
                } else if (evt.WindowFocusChanged || evt.WindowsChanged || evt.WindowOpenedOrChanged || evt.WindowClosed) {
                    focusedWinProc.running = false
                    focusedWinProc.running = true
                }
            }
        }
        onExited: (code) => wsRestart.restart()
    }

    /* ---------------------------------------------------------------- active window pill */
    property string activeAppName: ""
    property string activeAppIcon: ""

    Process {
        id: focusedWinProc
        command: ["sh", "-c", `${shell.niriSockInit} exec niri msg --json focused-window`]
        running: true
        stdout: StdioCollector {
            onStreamFinished: {
                let win = null
                try {
                    win = JSON.parse(this.text)
                } catch (e) {
                    return
                }
                if (!win || !win.id) {
                    shell.activeAppName = ""
                    shell.activeAppIcon = ""
                    return
                }
                const appId = String(win.app_id || "").trim()
                const title = String(win.title || "").trim()
                const entry = appId.length > 0 ? (DesktopEntries.heuristicLookup(appId) ?? DesktopEntries.byId(appId)) : null
                const pretty = entry && entry.name ? entry.name : (appId.length > 0 ? appId.split(".").pop() : title)
                shell.activeAppName = pretty.length > 0 ? (pretty.charAt(0).toUpperCase() + pretty.slice(1)) : ""
                shell.activeAppIcon = entry && entry.icon ? shell.resolveAppIcon(entry.icon) : (appId.length > 0 ? shell.resolveAppIcon(appId) : "")
            }
        }
    }

    function applyWs(list) {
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
            const list = st.list.map(w => ({
                id: w.id,
                idx: w.idx,
                name: w.name,
                focused: w.id === id ? focused : false,
                urgent: w.urgent,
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
            shell.hasUnread = true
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
    property bool calendarOpen: false

    function toggleCalendar() {
        calendarOpen = !calendarOpen
        if (calendarOpen) {
            if (islandWindow) {
                islandWindow.powerOpen = false
                islandWindow.trayOpen = false
                islandWindow.expanded = false
            }
            closeLauncher()
        }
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
        shell.walCycleEnabled = mins > 0
        shell.walCycleMins = mins
        Quickshell.execDetached(["vitrina-walcycle", "set", String(mins)])
    }

    function setRiceMode(mode) {
        if (shell.riceChoice === mode)
            return
        shell.ricePreference = mode
        if (mode !== "auto")
            shell.riceMode = mode
        Quickshell.execDetached(["rice-mode", mode])
    }

    function applyWallpaper(path) {
        if (!path || path.length === 0)
            return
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
                    out.push({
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
        running: shell.islandExpanded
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
    property bool launcherReady: false
    property var launcherScreen: null
    property string launcherMode: "apps"
    property string launcherQuery: ""
    property int launcherIndex: 0
    property var launcherItems: []
    property string launcherHint: ""
    property bool launcherLoading: false
    property var windowData: []
    property string notifTarget: ""
    property string emojiRaw: ""
    property var emojiData: []
    property bool emojiLoaded: false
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

    IpcHandler {
        target: "vitrina"

        function launcher(mode: string): void {
            shell.openLauncher(mode)
        }

        function close(): void {
            shell.closeLauncher()
        }

        function calendar(): void {
            shell.toggleCalendar()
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
        stdout: StdioCollector {
            onStreamFinished: {
                const lines = this.text.split("\n").filter(l => l.length > 0)
                shell.fileResults = lines
                if (shell.launcherOpen && shell.launcherMode === "apps")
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
            const terms = shell.launcherQuery.trim().split(/\s+/).filter(t => t.length > 0)
            if (terms.length === 0)
                return
            fileProc.command = ["plocate", "-i", "-b", "-l", "12", "--"].concat(terms)
            fileProc.running = false
            fileProc.running = true
        }
    }

    function scheduleFileSearch() {
        if (!launcherOpen || launcherMode !== "apps") {
            fileSearchTimer.stop()
            return
        }
        if (launcherQuery.trim().length < 2) {
            fileSearchTimer.stop()
            if (fileResults.length > 0) {
                fileResults = []
                refreshLauncher()
            }
            return
        }
        fileSearchTimer.restart()
    }

    /* qalc fallback for the operation slot: the JS evaluator covers plain
       arithmetic instantly, and anything it can't parse (units, currency,
       hex, …) goes to libqalculate, debounced. Only numeric-looking queries
       are sent, since qalc happily reads bare words as units. */
    property string calcQuery: ""
    property string calcResult: ""
    property bool calcRunning: false

    Process {
        id: calcProc
        stdout: StdioCollector {
            onStreamFinished: {
                const text = this.text.replace(/\x1b\[[0-9;]*m/g, "").trim()
                shell.calcResult = text.replace(/\s*\n\s*/g, " ")
                shell.calcRunning = false
                if (shell.launcherOpen)
                    shell.refreshLauncher()
            }
        }
    }

    Timer {
        id: calcTimer
        interval: 160
        onTriggered: {
            const q = shell.launcherQuery.trim()
            shell.calcQuery = q
            shell.calcRunning = true
            calcProc.command = ["qalc", "-t", "--color=0", "--", q]
            calcProc.running = false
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
        const q = launcherQuery.trim()
        if (q === calcQuery)
            return
        if (!launcherOpen || !calcEligible()) {
            calcTimer.stop()
            calcQuery = q
            calcResult = ""
            calcRunning = false
            return
        }
        calcResult = ""
        calcTimer.restart()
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
        if (launcherOpen && launcherMode === target) {
            if (launcherClosing) {
                /* mid-close-animation: the toggle acts as a cancel */
                launcherClosing = false
                launcherCloseTimer.stop()
            } else {
                closeLauncher()
            }
            return
        }
        launcherClosing = false
        launcherCloseTimer.stop()
        launcherMode = target
        launcherQuery = ""
        launcherIndex = 0
        fileResults = []
        launcherOpen = true
        launcherReady = false
        launcherScreen = null
        /* niri only gives exclusive keyboard focus to layer surfaces on the
           active output, so the overlay must map on the focused screen */
        launcherScreenProc.running = false
        launcherScreenProc.running = true
        if (islandWindow) {
            islandWindow.powerOpen = false
            islandWindow.trayOpen = false
        }
        calendarOpen = false
        if (target === "windows")
            windowProc.running = true
        else if (target === "emoji")
            ensureEmoji()
        else if (target === "clipboard")
            clipboardFile.reload()
        refreshLauncher()
        scheduleFileSearch()
        scheduleCalc()
    }

    function closeLauncher() {
        if (!launcherOpen || launcherClosing)
            return
        /* keep the overlay alive briefly so the panel can shrink back to
           pill size before its window is destroyed */
        launcherClosing = true
        launcherCloseTimer.restart()
    }

    function setLauncherMode(mode) {
        if (mode === launcherMode)
            return
        launcherMode = mode
        launcherQuery = ""
        launcherIndex = 0
        if (mode === "windows")
            windowProc.running = true
        else if (mode === "emoji")
            ensureEmoji()
        else if (mode === "clipboard")
            clipboardFile.reload()
        if (mode !== "apps")
            fileResults = []
        refreshLauncher()
        scheduleFileSearch()
        scheduleCalc()
    }

    function setLauncherQuery(query) {
        const next = String(query)
        if (next === launcherQuery)
            return
        launcherQuery = next
        launcherIndex = 0
        refreshLauncher()
        scheduleFileSearch()
        scheduleCalc()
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
       shell's cgroup, and with it one CPU priority (frogix.focus-priority)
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
                runPower(["hyprlock", "--grace", "0"])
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
        launcherLoading = false
        if (launcherMode === "apps") {
            launcherItems = everythingLauncherItems()
            launcherHint = "No apps, files or math match."
        } else if (launcherMode === "windows") {
            launcherLoading = windowProc.running
            launcherItems = windowLauncherItems()
            launcherHint = launcherLoading ? "Loading windows…" : "No windows match."
        } else if (launcherMode === "calc") {
            launcherItems = calcLauncherItems()
            launcherHint = "Type an expression — e.g. (12 + 3) * 4 or sqrt(2). Enter copies the result."
        } else if (launcherMode === "emoji") {
            ensureEmoji()
            launcherItems = emojiLauncherItems()
            launcherHint = emojiLoaded ? "No emoji match." : "Emoji dataset is not installed yet."
        } else if (launcherMode === "clipboard") {
            launcherItems = clipboardLauncherItems()
            launcherHint = "No clipboard history entries match."
        }
        if (launcherIndex >= launcherItems.length)
            launcherIndex = Math.max(0, launcherItems.length - 1)
    }

    property var appIconCache: ({})

    function resolveAppIcon(iconName) {
        if (!iconName || iconName.length === 0)
            return ""
        if (appIconCache[iconName] === undefined)
            appIconCache[iconName] = Quickshell.iconPath(iconName, true)
        return appIconCache[iconName]
    }

    function appLauncherItems() {
        const terms = launcherTerms()
        const query = launcherNorm(launcherQuery).trim()
        const out = []
        const apps = DesktopEntries.applications.values
        for (let i = 0; i < apps.length; i++) {
            const entry = apps[i]
            if (entry.noDisplay)
                continue
            const haystack = launcherNorm([entry.name, entry.genericName, entry.comment, entry.id, entry.keywords.join(" "), entry.categories.join(" ")].join(" "))
            if (!launcherMatches(haystack, terms))
                continue
            const name = launcherNorm(entry.name)
            const score = query.length === 0 ? 0 : (name.startsWith(query) ? 0 : (name.includes(query) ? 1 : 2))
            out.push({
                score: score,
                name: entry.name,
                item: {
                    kind: "app",
                    entryId: entry.id,
                    title: entry.name,
                    subtitle: entry.genericName.length > 0 ? entry.genericName : entry.comment,
                    icon: resolveAppIcon(entry.icon)
                }
            })
        }
        out.sort((a, b) => a.score - b.score || a.name.localeCompare(b.name))
        return out.slice(0, 200).map(x => x.item)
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
            { title: "Lock Screen", subtitle: "System  ·  Lock session", keys: "lock screen hyprlock", action: "lock" },
            { title: "Suspend", subtitle: "System  ·  Lock and sleep", keys: "suspend sleep", action: "suspend" },
            { title: "Reboot", subtitle: "System  ·  Restart machine", keys: "reboot restart", action: "reboot" },
            { title: "Shutdown", subtitle: "System  ·  Power off machine", keys: "shutdown poweroff halt", action: "shutdown" },
            { title: nightLight ? "Turn Off Night Light" : "Turn On Night Light", subtitle: "Controls  ·  Color temperature", keys: "night light sunset redshift", action: "nightlight" },
            { title: dnd ? "Disable Do Not Disturb" : "Enable Do Not Disturb", subtitle: "Controls  ·  Mute notification previews", keys: "dnd do not disturb mute notifications", action: "dnd" },
            { title: caffeine ? "Disable Caffeine" : "Enable Caffeine", subtitle: "Controls  ·  Keep screen awake", keys: "caffeine awake inhibit idle", action: "caffeine" },
            { title: recording ? "Stop Screen Recording" : "Start Screen Recording", subtitle: "Capture  ·  Record main monitor", keys: "record recording screen video", action: "record" },
            { title: "Screenshot Region", subtitle: "Capture  ·  Select area", keys: "screenshot region area capture snip", action: "capture", actionArg: "region" },
            { title: "Screenshot Screen", subtitle: "Capture  ·  Full monitor", keys: "screenshot screen full monitor capture", action: "capture", actionArg: "screen" },
            { title: "Screenshot Window", subtitle: "Capture  ·  Active window", keys: "screenshot window capture", action: "capture", actionArg: "window" },
            { title: "Color Picker", subtitle: "Capture  ·  Pick hex color under cursor", keys: "color picker eyedropper hex hyprpicker", action: "capture", actionArg: "color" },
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
        const apps = appLauncherItems()
        out.push.apply(out, query.length === 0 ? apps : apps.slice(0, 12))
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
                icon: Quickshell.iconPath("text-x-generic", true)
            })
        }
        return out
    }

    function windowLauncherItems() {
        const terms = launcherTerms()
        const out = []
        for (let i = 0; i < windowData.length; i++) {
            const win = windowData[i]
            const title = win.title && win.title.length > 0 ? win.title : (win.app_id || "Untitled")
            const app = win.app_id || ""
            if (!launcherMatches(launcherNorm(title + " " + app), terms))
                continue
            let icon = ""
            if (app.length > 0) {
                const entry = DesktopEntries.heuristicLookup(app)
                if (entry && entry.icon.length > 0)
                    icon = Quickshell.iconPath(entry.icon, true)
                if (icon.length === 0)
                    icon = Quickshell.iconPath(app, true)
            }
            out.push({
                kind: "window",
                windowId: win.id,
                title: title,
                subtitle: app + (win.is_focused ? "  ·  focused" : ""),
                icon: icon
            })
        }
        out.sort((a, b) => (a.subtitle.endsWith("focused") ? 0 : 1) - (b.subtitle.endsWith("focused") ? 0 : 1) || a.title.localeCompare(b.title))
        return out
    }

    function ensureEmoji() {
        if (emojiLoaded || emojiRaw.length === 0)
            return
        const lines = emojiRaw.split("\n")
        const out = []
        for (let i = 0; i < lines.length; i++) {
            const line = lines[i]
            if (line.length === 0)
                continue
            const parts = line.split("\t")
            if (parts.length < 2)
                continue
            const category = parts[1] || ""
            const subcategory = parts[2] || ""
            const name = parts[3] || ""
            const keywords = parts[4] || ""
            out.push({
                char: parts[0],
                name: name,
                category: category,
                haystack: launcherNorm([category, subcategory, name, keywords].join(" "))
            })
        }
        emojiData = out
        emojiLoaded = true
    }

    function emojiLauncherItems() {
        if (!emojiLoaded)
            return []
        const terms = launcherTerms()
        const query = launcherNorm(launcherQuery).trim()
        const out = []
        for (let i = 0; i < emojiData.length; i++) {
            const emoji = emojiData[i]
            if (!launcherMatches(emoji.haystack, terms))
                continue
            const name = launcherNorm(emoji.name)
            const score = query.length === 0 ? 0 : (name.startsWith(query) ? 0 : (name.includes(query) ? 1 : 2))
            out.push({ score: score, emoji: emoji })
        }
        out.sort((a, b) => a.score - b.score || a.emoji.name.localeCompare(b.emoji.name))
        return out.slice(0, 200).map(x => ({
            kind: "emoji",
            char: x.emoji.char,
            title: x.emoji.name,
            subtitle: x.emoji.category,
            icon: "",
            copyText: x.emoji.char
        }))
    }

    function clipboardLauncherItems() {
        const terms = launcherTerms()
        const query = launcherNorm(launcherQuery).trim()
        const out = []
        for (let i = 0; i < clipboardHist.length; i++) {
            const entry = clipboardHist[i]
            const haystack = launcherNorm(entry.value)
            if (!launcherMatches(haystack, terms))
                continue
            /* score by recency when idle, alphabetically when searching */
            const score = query.length === 0 ? i : 0
            const display = entry.value.replace(/\n/g, " ").trim()
            out.push({
                score: score,
                display: display,
                value: entry.value,
                filePath: entry.filePath
            })
        }
        out.sort((a, b) => query.length === 0 ? a.score - b.score : (a.score - b.score || a.display.localeCompare(b.display)))
        return out.slice(0, 100).map(x => ({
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
        if (calcEligible() || (calcRunning && expression === calcQuery))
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
        /* drop the window first — resetting closing while the panel still
           exists would flip it back to "shown" before destruction */
        launcherOpen = false
        launcherReady = false
        launcherClosing = false
        launcherQuery = ""
        launcherIndex = 0
        launcherItems = []
        launcherHint = ""
    }

    Timer {
        id: launcherCloseTimer
        /* the panel shrink animation runs 240ms */
        interval: 260
        onTriggered: shell.launcherFinishClose()
    }

    Timer {
        id: launcherFocusTimer
        property int windowId: 0
        /* must outlast the close animation — the overlay holds keyboard
           focus until its window is destroyed */
        interval: 340
        onTriggered: {
            if (windowId > 0)
                Quickshell.execDetached(["sh", "-c", `${shell.niriSockInit} exec niri msg action focus-window --id ${windowId}`])
        }
    }

    Connections {
        target: DesktopEntries
        function onApplicationsChanged() {
            shell.appIconCache = ({})
            if (shell.launcherOpen && (shell.launcherMode === "apps" || shell.launcherMode === "all"))
                shell.refreshLauncher()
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
                shell.launcherScreen = Quickshell.screens.find(s => s.name === name) || shell.mainScreen
                shell.launcherReady = true
            }
        }
    }

    Process {
        id: windowProc
        command: ["sh", "-c", `${shell.niriSockInit} exec niri msg --json windows`]
        running: false
        onRunningChanged: {
            if (shell.launcherOpen && shell.launcherMode === "windows")
                shell.refreshLauncher()
        }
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

    FileView {
        id: emojiFile
        path: `${Quickshell.env("HOME")}/.local/share/vitrina/emojis.txt`
        printErrors: false
        onLoaded: {
            shell.emojiRaw = text()
            if (shell.launcherOpen && shell.launcherMode === "emoji")
                shell.ensureEmoji()
        }
        onLoadFailed: shell.emojiRaw = ""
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
                                pinned: entry.pinned === true,
                                recorded: entry.recorded || "",
                                /* clipse stores images as "📷 name.png" in value
                                   and the real file in filePath ("null" for text) */
                                filePath: entry.filePath && entry.filePath !== "null" ? entry.filePath : ""
                            })
                        }
                    }
                }
            } catch (e) {
                /* JSON parse may fail while clipse is writing; keep old data */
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
        interval: 260 /* must outlast the close animation — drop keyboard focus first */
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
    property bool hasUnread: false
    property real lastMpris: 0
    property var visHeights: [0.7, 0.3, 0.9, 0.45, 0.8, 0.35]

    /* synced lyrics for the header, fetched from lrclib.net. lyricsKey is the
       track the fetched lines belong to, so pausing/resuming never refetches.
       lyricIndex is -1 whenever no line is live, which keeps the header slot
       empty instead of showing stale text. */
    property string lyricsKey: ""
    property var lyricsQueue: []
    property var lyricsWanted: null
    property var lyrics: []
    property int lyricIndex: -1
    property string lyricLine: (lyricIndex >= 0 && lyricIndex < lyrics.length) ? lyrics[lyricIndex].text : ""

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
            isPlaying = !isPlaying
            /* resume drift from here so the lyric does not jump while the
               next playerctl poll is still 800ms away */
            mprisAt = Date.now()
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

    Timer {
        id: visTimer
        interval: 130
        running: shell.isPlaying
        repeat: true
        onRunningChanged: {
            if (!running)
                shell.visHeights = [0, 0, 0, 0, 0, 0]
        }
        onTriggered: {
            shell.visHeights = [
                0.15 + Math.random() * 0.85,
                0.15 + Math.random() * 0.85,
                0.15 + Math.random() * 0.85,
                0.15 + Math.random() * 0.85,
                0.15 + Math.random() * 0.85,
                0.15 + Math.random() * 0.85
            ]
        }
    }

    /* lyrics follow the player-reported position and drift it forward between
       the 1s polls, so a line flips at its timestamp without extra polling */
    Timer {
        id: lyricTick
        interval: 250
        running: shell.isPlaying && shell.lyrics.length > 0
        repeat: true
        triggeredOnStart: true
        onRunningChanged: {
            if (!running)
                shell.lyricIndex = -1
        }
        onTriggered: {
            /* only a line from the track that is actually playing may show */
            if (!shell.isPlaying || shell.lyrics.length === 0 || (String(shell.artistName || "") + "\u0000" + String(shell.trackName || "")) !== shell.lyricsKey) {
                shell.lyricIndex = -1
                return
            }
            /* drift the last sampled position forward so a line flips at its
               timestamp instead of waiting for the next 1s playerctl poll */
            const pos = shell.mprisPos + (Date.now() - shell.mprisAt) / 1000
            /* switch half a second early so the next line can be anticipated */
            shell.lyricIndex = shell.lyricIndexAt(pos + 0.5)
        }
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
        /* the key this process was started for; a response is only applied
           when it still matches shell.lyricsKey, so a slow request for the
           previous track can never paint over the current one */
        property string fetchKey: ""
        stdout: StdioCollector {
            onStreamFinished: {
                const k = lyricsProc.fetchKey
                let lines = []
                try {
                    const data = JSON.parse(this.text)
                    /* /api/search returns every known recording; /api/get
                       returns a single best match which is sometimes a
                       plain-only entry, so prefer the search list and pick a
                       synced candidate that matches the playing track */
                    if (Array.isArray(data)) {
                        const best = shell.pickSynced(data)
                        if (best)
                            lines = shell.parseLrc(best.syncedLyrics)
                    } else if (data && data.syncedLyrics) {
                        lines = shell.parseLrc(data.syncedLyrics)
                    }
                } catch (e) {
                    lines = [] /* 404 body or transient parse issue — no lyrics */
                }
                if (k === shell.lyricsKey) {
                    if (lines.length > 0) {
                        shell.lyrics = lines
                        shell.lyricIndex = -1
                    } else if (shell.lyricsQueue.length > 1) {
                        /* the precise query found nothing; retry the looser
                           free-text search before giving up */
                        shell.lyricsQueue = shell.lyricsQueue.slice(1)
                        shell.startLyricsFetch()
                    } else {
                        shell.lyrics = []
                        shell.lyricIndex = -1
                    }
                    return
                }
                /* the track changed while this request was in flight: follow
                   up now that the process is free */
                if (shell.lyricsKey.length > 0)
                    shell.startLyricsFetch()
            }
        }
    }

    function startLyricsFetch() {
        if (lyricsKey.length === 0 || lyricsQueue.length === 0)
            return
        lyricsProc.fetchKey = lyricsKey
        /* lrclib asks every client to identify itself with a User-Agent; a
           bare curl UA is a throttling candidate and a throttle reads as
           "no lyrics" here */
        lyricsProc.command = [
            "curl",
            "-sf",
            "--max-time",
            "10",
            "-H",
            "User-Agent: vitrina/1.0 (frogix quickshell)",
            "--",
            lyricsQueue[0]
        ]
        lyricsProc.running = false
        lyricsProc.running = true
    }

    function scheduleLyrics(player) {
        /* keyed on artist+title only, so a pause/resume of the same track is a
           no-op and the fetched lines stay cached; display is gated separately
           in lyricTick on there being a playing player for this track */
        const has = player !== null && player !== undefined && String(player.title || "").length > 0
        const key = has ? String(player.artist || "") + "\u0000" + String(player.title || "") : ""
        if (key === lyricsKey)
            return
        lyricsKey = key
        lyrics = []
        lyricIndex = -1
        lyricsQueue = []
        lyricsWanted = null
        if (!has)
            return
        const album = String(player.album || "")
        const len = Number(player.length) || 0
        const variants = lyricsVariants(player)
        lyricsWanted = { variants: variants, album: album, length: len }
        const queue = []
        const add = url => {
            if (queue.indexOf(url) < 0)
                queue.push(url)
        }
        /* precise lookups first — one per reading of the metadata — then the
           free-text search, which is far more forgiving about the exact
           spelling of either field */
        for (let i = 0; i < variants.length; i++) {
            const q = variants[i].query
            if (q.artist.length > 0)
                add("https://lrclib.net/api/search?track_name=" + encodeURIComponent(q.title) + "&artist_name=" + encodeURIComponent(q.artist))
        }
        for (let i = 0; i < variants.length; i++) {
            const q = variants[i].query
            add("https://lrclib.net/api/search?q=" + encodeURIComponent((q.artist.length > 0 ? q.artist + " " : "") + q.title))
        }
        lyricsQueue = queue
        /* if a fetch is already running, its completion handler will pick up
           the new queue; never restart it mid-flight */
        if (!lyricsProc.running)
            startLyricsFetch()
    }

    /* the ways this track can be spelled in a database, best first. YouTube
       and other web players report the upload channel as the artist
       ("Artist - Topic", "ArtistVEVO") and leave the upload decoration in the
       title ("(Official Video)", "[4K Remaster]"), and lrclib searches both
       strings literally — that mismatch is why video sources never matched. */
    function lyricsVariants(player) {
        const artist = lyricArtistClean(String(player.artist || ""))
        const artistNorm = lyricNorm(artist)
        const title = lyricTitleClean(String(player.title || ""))
        const out = []
        const seen = []
        const add = (t, a) => {
            const k = t.toLowerCase() + "\u0000" + a.toLowerCase()
            /* a handful of readings is plenty; the list is only walked until
               one of them produces a match */
            if (t.length === 0 || seen.indexOf(k) >= 0 || out.length >= 6)
                return
            seen.push(k)
            out.push({ query: { title: t, artist: a }, title: lyricNorm(t), artist: lyricNorm(a) })
        }
        const splitOf = t => t.match(/^(.{2,60}?)\s+[-\u2013\u2014]\s+(.+)$/)
        const titles = []
        const addTitle = t => {
            const v = t.trim()
            if (v.length > 0 && titles.indexOf(v) < 0 && titles.length < 3)
                titles.push(v)
        }
        /* candidate titles, most literal first: the cleaned title, then the
           same title with one trailing pipe segment removed at a time
           ("Song | A COLORS SHOW" -> "Song"), then with trailing bracket
           groups dropped, so a "(Live on KEXP)" suffix cannot zero out the
           search. Pipe segments are never searched on their own: upload
           context such as "A COLORS SHOW" exists in lrclib as a track title
           and would match another artist's video. */
        addTitle(title)
        const parts = title.split(/\s*[|\uff5c]\s*/)
        while (parts.length > 1) {
            parts.pop()
            addTitle(parts.join(" | "))
        }
        let core = title
        while (core.length > 0) {
            const cut = core.replace(/\s*[([][^)\]]*[)\]]\s*$/, "").trim()
            if (cut === core)
                break
            addTitle(cut)
            core = cut
        }
        /* no artist field at all: all the metadata says is "Artist - Song" */
        if (artistNorm.length === 0) {
            for (let i = 0; i < titles.length; i++) {
                const m = splitOf(titles[i])
                if (m)
                    add(m[2], m[1])
            }
        }
        for (let i = 0; i < titles.length; i++)
            add(titles[i], artist)
        for (let i = 0; i < titles.length; i++) {
            const m = splitOf(titles[i])
            if (m)
                add(m[2], m[1])
        }
        /* the artist field may still be an uploader that is not the performer,
           so title-only readings are kept as a last fallback */
        const withArtist = out.slice()
        for (let i = 0; i < withArtist.length; i++)
            add(withArtist[i].query.title, "")
        return out
    }

    /* drop upload-decoration brackets from a title, keeping the words that
       select a different recording (live, remix, acoustic, demo, sped up) */
    function lyricTitleClean(raw) {
        const cleaned = String(raw || "").replace(/[([][^)\]]*[)\]]/g, all => {
            const inner = all.toLowerCase().replace(/\./g, "")
            if (/\b(official|lyrics?|lyric video|audio|video|visuali[sz]er|hd|hq|hdr|4k|8k|mv|m\/v|explicit|clean|remaster(?:ed)?|colou?r coded|eng(?:lish)? sub(?:title)?s?)\b/.test(inner))
                return " "
            /* performer credits belong in the artist field, not the title */
            if (/\b(feat|ft|featuring|prod)\b/.test(inner))
                return " "
            return all
        })
        return cleaned.replace(/\s+/g, " ").trim()
    }

    function lyricArtistClean(raw) {
        let a = String(raw || "")
        a = a.replace(/\s*[-\u2013\u2014]\s*topic\s*$/i, "")
        a = a.replace(/\s*\(\s*topic\s*\)\s*$/i, "")
        a = a.replace(/\s*vevo\s*$/i, "")
        a = a.replace(/\s*[-\u2013\u2014]\s*official\s*$/i, "")
        return a.trim()
    }

    /* lowercase, drop feat./prod. credits and punctuation so that
       "\u201cWeird Al\u201d Yankovic" and "Weird Al Yankovic" compare equal */
    function lyricNorm(s) {
        return String(s || "")
            .toLowerCase()
            .replace(/[\u2018\u2019\u02bc']/g, "")
            .replace(/&/g, " and ")
            .replace(/[([]\s*(?:feat|ft|featuring|prod)\.?[^)\]]*[)\]]/g, " ")
            .replace(/[\u0021-\u002f\u003a-\u0040\u005b-\u0060\u007b-\u007e]/g, " ")
            .replace(/\s+/g, " ")
            .trim()
    }

    function lyricTitleMatch(a, b) {
        if (a.length === 0 || b.length === 0)
            return 45
        if (a === b)
            return 0
        const at = a.split(" ")
        const bt = b.split(" ")
        if (a.indexOf(b) >= 0 || b.indexOf(a) >= 0) {
            /* one word inside a longer title is the weakest possible signal
               ("Intro", "Home"), so it needs the artist to back it up */
            if (Math.min(at.length, bt.length) === 1 && Math.max(at.length, bt.length) > 2)
                return 18
            return 5
        }
        let hit = 0
        for (let i = 0; i < at.length; i++) {
            if (bt.indexOf(at[i]) >= 0)
                hit++
        }
        return Math.round((1 - hit / Math.max(at.length, bt.length)) * 45)
    }

    function lyricArtistMatch(a, b) {
        /* an empty side is unknown, not wrong */
        if (a.length === 0 || b.length === 0)
            return 10
        if (a === b)
            return 0
        const ap = a.replace(/ /g, "")
        const bp = b.replace(/ /g, "")
        if (ap === bp || ap.indexOf(bp) >= 0 || bp.indexOf(ap) >= 0)
            return 4
        const at = a.split(" ")
        const bt = b.split(" ")
        let hit = 0
        for (let i = 0; i < at.length; i++) {
            if (bt.indexOf(at[i]) >= 0)
                hit++
        }
        return hit / Math.max(at.length, bt.length) >= 0.5 ? 9 : 20
    }

    /* a YouTube upload of the album cut can run tens of seconds off (intro,
       outro, remaster), so runtime only nudges the ranking instead of
       eliminating the otherwise-correct candidate */
    function lyricDurationMatch(a, b) {
        if (!(a > 0) || !(b > 0))
            return 0
        const d = Math.abs(a - b)
        return d <= 3 ? 0 : Math.min(25, (d - 3) * 0.3)
    }

    /* score every synced result against the cleaned readings of the track and
       keep the closest: title and artist decide, runtime and album only break
       ties. A result whose title only half agrees is rejected unless the
       artist or the runtime vouches for it, so a fuzzy title match cannot pull
       in a different song from a popular uploader. */
    function pickSynced(results) {
        const want = lyricsWanted
        if (!want || !Array.isArray(results))
            return null
        const variants = want.variants || []
        const albumKey = lyricNorm(want.album)
        let best = null
        let bestScore = Infinity
        for (let i = 0; i < results.length; i++) {
            const r = results[i]
            if (!r || !r.syncedLyrics)
                continue
            const rTitle = lyricNorm(r.trackName)
            const rArtist = lyricNorm(r.artistName)
            const durScore = lyricDurationMatch(Number(want.length) || 0, Number(r.duration) || 0)
            let titleScore = 45
            let artistScore = 20
            for (let j = 0; j < variants.length; j++) {
                const v = variants[j]
                const t = lyricTitleMatch(v.title, rTitle)
                /* no artist in this reading means unknown, not correct */
                const a = v.artist.length > 0 ? lyricArtistMatch(v.artist, rArtist) : 10
                if (t + a < titleScore + artistScore) {
                    titleScore = t
                    artistScore = a
                }
            }
            const close = titleScore <= 10 && (artistScore <= 9 || durScore <= 0)
            if (!close && !(titleScore <= 25 && artistScore <= 9))
                continue
            let score = titleScore + artistScore + durScore
            if (albumKey.length > 0 && lyricNorm(r.albumName) !== albumKey)
                score += 6
            if (score < bestScore) {
                bestScore = score
                best = r
            }
        }
        return best
    }

    /* parse LRC into sorted {time, text} pairs; a row may carry several
       leading [mm:ss.xx] stamps and enhanced-LRC <mm:ss.xx> word tags */
    function parseLrc(raw) {
        const out = []
        const rows = String(raw || "").split("\n")
        for (let i = 0; i < rows.length; i++) {
            const row = rows[i]
            const re = /\[(\d+):(\d+(?:\.\d+)?)\]/g
            const stamps = []
            let pos = 0
            let m
            while ((m = re.exec(row)) !== null) {
                if (m.index !== pos)
                    break
                stamps.push(parseInt(m[1]) * 60 + parseFloat(m[2]))
                pos = re.lastIndex
            }
            const text = row.slice(pos).replace(/<\d+:\d+(?:\.\d+)?>/g, "").trim()
            for (let j = 0; j < stamps.length; j++) {
                if (text.length > 0)
                    out.push({ time: stamps[j], text: text })
            }
        }
        out.sort((a, b) => a.time - b.time)
        return out
    }

    function lyricIndexAt(pos) {
        const lines = lyrics
        let idx = -1
        for (let i = 0; i < lines.length; i++) {
            if (lines[i].time <= pos)
                idx = i
            else
                break
        }
        return idx
    }

    /* seconds until the next line is displayed. Lines switch 0.5s early, so
       the deadline is next.time - 0.5 at the current (drifted) position. */
    function lyricRemaining() {
        if (lyricIndex < 0 || lyricIndex + 1 >= lyrics.length)
            return 0
        const now = mprisPos + (Date.now() - mprisAt) / 1000 + 0.5
        return Math.max(0, lyrics[lyricIndex + 1].time - now)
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

    function wifiConnect(ssid, pw) {
        wifiAct.running = false
        wifiAct.command = pw.length > 0 ? ["iwctl", "station", "wlan0", "connect", ssid, "--passphrase", pw] : ["iwctl", "station", "wlan0", "connect", ssid]
        wifiAct.running = true
    }

    function wifiDisconnect() {
        wifiAct.running = false
        wifiAct.command = ["iwctl", "station", "wlan0", "disconnect"]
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
        command: ["sh", "-c", "iwctl station wlan0 get-networks 2>/dev/null; echo '===CONN'; iwctl station wlan0 show 2>/dev/null | grep -i 'connected network'"]
        stdout: StdioCollector {
            onStreamFinished: {
                const raw = this.text.replace(/\x1b\[[0-9;]*m/g, "")
                const parts = raw.split("===CONN")
                const table = parts[0] ?? ""
                const connPart = parts[1] ?? ""
                const cm = connPart.match(/connected network\s+(.+)$/im)
                const connectedSsid = cm ? cm[1].trim() : ""
                shell.wifiSsid = connectedSsid
                const nets = []
                const lines = table.split("\n")
                for (let i = 0; i < lines.length; i++) {
                    const t = lines[i].trim()
                    if (t.length === 0 || t.startsWith("---") || t.indexOf("Network name") >= 0 || t.indexOf("Available networks") >= 0)
                        continue
                    const cleaned = t.replace(/^>\s*/, "")
                    const cols = cleaned.split(/\s{2,}/)
                    if (cols.length < 2)
                        continue
                    const ssid = cols[0]
                    const security = cols[1] ?? ""
                    nets.push({
                        ssid: ssid,
                        security: security,
                        secured: security.length > 0 && security !== "open",
                        signal: cols[2] ?? "",
                        connected: t.startsWith(">") || (connectedSsid.length > 0 && ssid === connectedSsid)
                    })
                }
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
            required property var modelData
            screen: modelData
            anchors {
                top: true
                left: true
                right: true
            }
            implicitHeight: (island.expanded || island.powerOpen || island.trayOpen || shell.calendarOpen) ? modelData.height : (Math.max(morph.height, powerPill.height, trayPill.height) + 6)
            exclusiveZone: 30
            exclusionMode: ExclusionMode.Normal
            color: "transparent"
            readonly property bool menuOpen: island.expanded || island.powerOpen || island.trayOpen || shell.calendarOpen
            WlrLayershell.keyboardFocus: island.menuOpen ? WlrKeyboardFocus.Exclusive : ((island.connView === "wifi" && island.pendingSsid.length > 0) ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None)
            mask: Region {
                item: (island.powerOpen || island.trayOpen || island.expanded || shell.calendarOpen) ? outsideCatcher : morph
                Region {
                    item: wsPill
                }
                Region {
                    item: appPill
                }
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
                shell.calendarOpen = false
            }

            Behavior on implicitHeight {
                NumberAnimation {
                    duration: 240
                    easing.type: Easing.OutCubic
                }
            }

            SystemClock {
                id: clk
                precision: SystemClock.Minutes
            }

            property bool expanded: false
            onExpandedChanged: {
                shell.islandExpanded = expanded
                if (expanded) {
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
            readonly property int tabIndex: tab === "settings" ? 1 : 0
            readonly property int panelMaxH: Math.min(690, modelData.height - 80)
            /* calendar morph target: a 280-wide calendar plus 12px side padding,
               and header row + gap + calendar height + bottom padding */
            readonly property int calW: 304
            readonly property int calH: calCard.implicitHeight + 48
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
            property string pendingSsid: ""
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
            property var visHeights: shell.visHeights

            function toggleExpand() {
                expanded = !expanded
                powerOpen = false
                shell.calendarOpen = false
                if (expanded) {
                    playerIndex = 0
                    shell.hasUnread = false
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

        Rectangle {
                        id: morph
                        anchors.top: parent.top
                        anchors.topMargin: 2
                        anchors.horizontalCenter: parent.horizontalCenter
                        property bool miniPlayerOpen: false
                        readonly property bool notifExpanded: notifRow.active && notifHoverHandler.hovered
                        readonly property bool miniActive: miniPlayerOpen && !island.expanded && !shell.calendarOpen && !notifRow.active && island.hasPlayer
                        readonly property bool open: island.expanded || shell.calendarOpen
                        width: island.expanded ? 740 : (shell.calendarOpen ? island.calW : (morph.notifExpanded ? 380 : (morph.miniActive ? Math.max(344, headRow.width + 24) : (notifRow.active ? notifRow.width + 24 : headRow.width + 24))))
                        height: island.expanded ? Math.min(cols.implicitHeight + cols.y + 16, island.panelMaxH) : (shell.calendarOpen ? island.calH : (morph.notifExpanded ? Math.min(notifExpandedCard.implicitHeight + 24, 240) : (morph.miniActive ? 86 : 26)))
                        radius: morph.open ? 22 : ((morph.notifExpanded || morph.miniActive) ? 18 : 13)
                        color: Colors.bg
                        border.width: 1
                        border.color: Colors.alpha(Colors.accent, "3d")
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
                    if (!morphMenuHover.hovered && morph.open && !pwInput.activeFocus && !scratchEdit.activeFocus) {
                        island.expanded = false
                        shell.calendarOpen = false
                    }
                }
            }

            HoverHandler {
                id: notifHoverHandler
                enabled: notifRow.active
                onHoveredChanged: shell.notifHovering = hovered && notifRow.active
            }

            HoverHandler {
                id: pillHoverHandler
                enabled: !island.expanded && !shell.calendarOpen && !notifRow.active && island.hasPlayer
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
                    if (pillHoverHandler.hovered && !island.expanded && !shell.calendarOpen && !notifRow.active && island.hasPlayer)
                        morph.miniPlayerOpen = true
                }
            }



            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
            }

            Behavior on width {
                NumberAnimation {
                    duration: 240
                    easing.type: Easing.OutCubic
                }
            }

            Behavior on height {
                NumberAnimation {
                    duration: 240
                    easing.type: Easing.OutCubic
                }
            }

            Behavior on radius {
                NumberAnimation {
                    duration: 200
                }
            }

            Row {
                id: headRow
                x: (morph.width - headRow.width) / 2
                y: 0
                height: 26
                spacing: 8
                opacity: notifRow.active ? 0 : 1
                visible: opacity > 0.01

                Behavior on opacity {
                    NumberAnimation {
                        duration: 180
                    }
                }

                ClippingRectangle {
                    visible: island.activePlayer !== null && island.activePlayer.art.length > 0 && !island.expanded
                    width: 16
                    height: 16
                    radius: 4
                    anchors.verticalCenter: parent.verticalCenter
                    color: Colors.alpha(Colors.accent, "22")

                    Image {
                        anchors.fill: parent
                        source: island.activePlayer ? island.activePlayer.art : ""
                        sourceSize: Qt.size(32, 32)
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                    }
                }


                Row {
                    height: parent.height
                    spacing: 2

                    Repeater {
                        model: 6

                        delegate: Rectangle {
                            required property int index
                            width: 3
                            radius: 1.5
                            anchors.verticalCenter: parent.verticalCenter
                            height: 3 + (island.hasPlayer ? island.visHeights[index] * 14 : 0)
                            color: island.isPlaying ? Colors.accent : Colors.muted
                            opacity: island.hasPlayer ? 1 : 0.35

                            Behavior on height {
                                NumberAnimation {
                                    duration: 90
                                }
                            }
                        }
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

                    function computeScrollMs() {
                        if (overflow <= 0)
                            return 0
                        /* time the marquee to the current line: finish shortly
                           before the next line swaps in */
                        const rem = shell.lyricRemaining()
                        if (rem > 0)
                            return Math.max(300, Math.min(rem * 1000 - 200, 8000))
                        /* last line has no deadline — use a readable pace */
                        return Math.max(1200, Math.min(overflow * 30, 8000))
                    }

                    Text {
                        id: lyricText
                        y: 0
                        height: lyricArea.height
                        verticalAlignment: Text.AlignVCenter
                        text: shell.lyricLine
                        color: Colors.alpha(Colors.accent, "d9")
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                    }

                    /* restart per line (not per text value) so a repeated
                       identical line still scrolls from the start; callLater
                       lets implicitWidth settle before measuring the overflow */
                    Connections {
                        target: shell
                        function onLyricIndexChanged() {
                            Qt.callLater(function () {
                                lyricText.x = 0
                                lyricArea.scrollMs = lyricArea.computeScrollMs()
                                lyricScroll.restart()
                                if (lyricText.text.length > 0)
                                    lyricEnter.restart()
                            })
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
                    width: 1
                    height: 11
                    radius: 0.5
                    color: Colors.alpha(Colors.fg, "26")
                    anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                    id: clockText
                    text: island.expanded ? (Qt.formatDateTime(clk.date, "dddd d MMMM") + " \u00b7 " + Qt.formatDateTime(clk.date, "HH:mm")) : Qt.formatDateTime(clk.date, "HH:mm")
                    color: Colors.fg
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    height: parent.height
                    verticalAlignment: Text.AlignVCenter
                }

                Text {
                    text: "\uf130"
                    font.family: "Maple Mono NF"
                    font.pixelSize: 11
                    color: Colors.accent2
                    height: parent.height
                    verticalAlignment: Text.AlignVCenter
                    visible: shell.micInUse
                    scale: visible ? 1 : 0

                    Behavior on scale {
                        NumberAnimation {
                            duration: 180
                            easing.type: Easing.OutBack
                        }
                    }
                }

                Text {
                    text: "\uf03d"
                    font.family: "Maple Mono NF"
                    font.pixelSize: 11
                    color: Colors.accent2
                    height: parent.height
                    verticalAlignment: Text.AlignVCenter
                    visible: shell.camInUse
                    scale: visible ? 1 : 0

                    Behavior on scale {
                        NumberAnimation {
                            duration: 180
                            easing.type: Easing.OutBack
                        }
                    }
                }

                Text {
                    text: "\uf1f6"
                    font.family: "Maple Mono NF"
                    font.pixelSize: 11
                    color: Colors.muted
                    height: parent.height
                    verticalAlignment: Text.AlignVCenter
                    visible: shell.dnd
                    scale: visible ? 1 : 0

                    Behavior on scale {
                        NumberAnimation {
                            duration: 180
                            easing.type: Easing.OutBack
                        }
                    }
                }

                Text {
                    text: "\uf0f4"
                    font.family: "Maple Mono NF"
                    font.pixelSize: 11
                    color: Colors.accent
                    height: parent.height
                    verticalAlignment: Text.AlignVCenter
                    visible: shell.caffeine
                    scale: visible ? 1 : 0

                    Behavior on scale {
                        NumberAnimation {
                            duration: 180
                            easing.type: Easing.OutBack
                        }
                    }
                }

                Rectangle {
                    width: 6
                    height: 6
                    radius: 3
                    color: Colors.accent
                    anchors.verticalCenter: parent.verticalCenter
                    visible: island.hasUnread && !island.expanded
                    scale: visible ? 1 : 0

                    Behavior on scale {
                        NumberAnimation {
                            duration: 180
                            easing.type: Easing.OutBack
                        }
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
                        font.pixelSize: 10
                        color: shell.timerRunning ? Colors.accent : Colors.muted
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: shell.fmtDuration(shell.timerRemaining)
                        font.family: "Maple Mono NF"
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        color: shell.timerRunning ? Colors.accent : Colors.muted
                    }
                }

                Rectangle {
                    id: recDotIndicator
                    width: 7
                    height: 7
                    radius: 3.5
                    color: Colors.accent2
                    anchors.verticalCenter: parent.verticalCenter
                    visible: shell.recording
                    scale: visible ? 1 : 0

                    Behavior on scale {
                        NumberAnimation {
                            duration: 180
                            easing.type: Easing.OutBack
                        }
                    }
                }
            }

                Row {
                    id: notifRow
                    readonly property bool active: shell.flashNotif !== null && !island.expanded && !shell.calendarOpen
                    onActiveChanged: {
                        if (!active)
                            shell.notifHovering = false
                    }
                    x: 12
                    y: 0
                    height: 26
                    spacing: 8
                    opacity: active && !morph.notifExpanded ? 1 : 0
                    visible: opacity > 0.01
                    Behavior on opacity {
                        NumberAnimation {
                            duration: 150
                        }
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "\uf0f3"
                        font.family: "Maple Mono NF"
                        font.pixelSize: 13
                        color: Colors.accent
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(implicitWidth, 240)
                        elide: Text.ElideRight
                        text: shell.flashNotif ? shell.flashNotif.summary : ""
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        color: Colors.fg
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: text.length > 0
                        width: Math.min(implicitWidth, 260)
                        elide: Text.ElideRight
                        text: shell.flashNotif && shell.flashNotif.body ? shell.flashNotif.body.replace(/\n/g, " ") : ""
                        font.pixelSize: 12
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
                        NumberAnimation {
                            duration: 160
                        }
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
                                font.pixelSize: 11
                                color: shell.flashNotif && shell.flashNotif.urgency === 2 ? Colors.accent2 : Colors.accent
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 22
                                elide: Text.ElideRight
                                text: shell.flashNotif && shell.flashNotif.appName ? shell.flashNotif.appName : "Notification"
                                font.pixelSize: 10
                                font.weight: Font.DemiBold
                                color: shell.flashNotif && shell.flashNotif.urgency === 2 ? Colors.accent2 : Colors.accent
                            }
                        }

                        Text {
                            id: toastCloseBtn
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            text: "\uf00d"
                            font.family: "Maple Mono NF"
                            font.pixelSize: 10
                            color: toastCloseHover.containsMouse ? Colors.fg : Colors.muted

                            Behavior on color {
                                ColorAnimation {
                                    duration: 120
                                }
                            }

                            MouseArea {
                                id: toastCloseHover
                                anchors.fill: parent
                                anchors.margins: -5
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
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
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        color: Colors.fg
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                    }

                    Text {
                        width: parent.width
                        visible: text.length > 0
                        text: shell.flashNotif && shell.flashNotif.body ? shell.flashNotif.body : ""
                        font.pixelSize: 11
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
                                radius: 7
                                color: toastActionHover.containsMouse ? Colors.alpha(Colors.accent, "2e") : Colors.alpha(Colors.fg, "0f")
                                border.width: 1
                                border.color: toastActionHover.containsMouse ? Colors.alpha(Colors.accent, "4d") : Colors.alpha(Colors.fg, "1c")

                                Behavior on color {
                                    ColorAnimation {
                                        duration: 120
                                    }
                                }

                                Text {
                                    id: toastActionLabel
                                    anchors.centerIn: parent
                                    text: modelData.text
                                    color: toastActionHover.containsMouse ? Colors.accent : Colors.fg
                                    font.pixelSize: 10
                                }

                                MouseArea {
                                    id: toastActionHover
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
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
                    color: shell.flashNotif && shell.flashNotif.urgency === 2 ? Colors.alpha(Colors.accent2, "cc") : Colors.alpha(Colors.accent, "aa")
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
                            shell.flashNotif = null
                            shell.notifHovering = false
                            shell.stopNotifCountdown()
                            return
                        }
                        if (shell.handleNotificationClick(shell.flashNotif)) {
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
                    y: 32
                    width: morph.width - 24
                    height: 44
                    z: 2
                    opacity: morph.miniActive ? 1 : 0
                    visible: opacity > 0.01

                    Behavior on opacity {
                        NumberAnimation {
                            duration: 150
                        }
                    }

                    Rectangle {
                        x: 0
                        y: -4
                        width: parent.width
                        height: 1
                        color: Colors.alpha(Colors.fg, "12")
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

                    ClippingRectangle {
                        id: miniArt
                        width: 40
                        height: 40
                        radius: 9
                        color: Colors.alpha(Colors.accent, "22")
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter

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
                            font.pixelSize: 16
                            color: Colors.accent
                        }
                    }

                    Column {
                        anchors.left: miniArt.right
                        anchors.leftMargin: 10
                        anchors.right: miniCtls.left
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 2

                        Text {
                            width: parent.width
                            text: island.activePlayer ? island.activePlayer.title : ""
                            color: Colors.fg
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }

                        Text {
                            width: parent.width
                            text: island.activePlayer ? island.activePlayer.artist : ""
                            color: Colors.muted
                            font.pixelSize: 10
                            elide: Text.ElideRight
                        }
                    }

                    Row {
                        id: miniCtls
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 10

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "\uf048"
                            font.family: "Maple Mono NF"
                            font.pixelSize: 13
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
                            radius: island.isPlaying ? 9 : 15
                            color: miniPlayHover.containsMouse ? Colors.alpha(Colors.accent, "d9") : Colors.accent

                            Behavior on radius {
                                NumberAnimation {
                                    duration: 220
                                    easing.type: Easing.OutBack
                                }
                            }

                            Text {
                                anchors.centerIn: parent
                                leftPadding: island.isPlaying ? 0 : 1
                                text: island.isPlaying ? "\uf04c" : "\uf04b"
                                font.family: "Maple Mono NF"
                                font.pixelSize: 12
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
                            font.pixelSize: 13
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
                x: (morph.width - headRow.width) / 2
                y: 0
                width: headRow.width
                height: 26
                enabled: !notifRow.active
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
                    /* the clock morphs the pill into the calendar, but only from
                       the collapsed bar; when expanded the header just collapses */
                    const p = clockText.mapFromItem(headHit, mouse.x, mouse.y)
                    const onClock = p.x >= 0 && p.x <= clockText.width && p.y >= 0 && p.y <= clockText.height
                    if (onClock && !island.expanded)
                        shell.toggleCalendar()
                    else
                        island.toggleExpand()
                }

                WheelHandler {
                    enabled: !island.expanded && !shell.calendarOpen && !notifRow.active
                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                    onWheel: (event) => {
                        if (event.angleDelta.y === 0)
                            return
                        const step = event.angleDelta.y > 0 ? 0.05 : -0.05
                        Wp.setSinkVolume(Wp.sinkVol + step)
                        event.accepted = true
                    }
                }
            }

            Calendar {
                id: calCard
                anchors.horizontalCenter: parent.horizontalCenter
                y: 34
                opacity: shell.calendarOpen ? 1 : 0
                visible: opacity > 0.01
                scale: shell.calendarOpen ? 1 : 0.96

                Behavior on opacity {
                    NumberAnimation {
                        duration: 140
                    }
                }

                Behavior on scale {
                    NumberAnimation {
                        duration: 160
                        easing.type: Easing.OutCubic
                    }
                }
            }

            Rectangle {
                id: tabBar
                x: 16
                y: 34
                width: tabRow.implicitWidth + 6
                height: 28
                radius: 10
                color: Colors.alpha(Colors.fg, "08")
                border.width: 1
                border.color: Colors.alpha(Colors.fg, "12")
                visible: island.expanded
                opacity: island.expanded ? 1 : 0

                Behavior on opacity {
                    NumberAnimation {
                        duration: 160
                    }
                }

                Rectangle {
                    id: tabPill
                    y: 3
                    height: parent.height - 6
                    width: tabRepeater.itemAt(island.tabIndex) ? tabRepeater.itemAt(island.tabIndex).width : 0
                    x: tabRepeater.itemAt(island.tabIndex) ? tabRepeater.itemAt(island.tabIndex).x + 3 : 0
                    radius: 7
                    color: Colors.alpha(Colors.accent, "2e")
                    border.width: 1
                    border.color: Colors.alpha(Colors.accent, "3d")

                    Behavior on x {
                        NumberAnimation {
                            duration: 220
                            easing.type: Easing.OutCubic
                        }
                    }

                    Behavior on width {
                        NumberAnimation {
                            duration: 220
                            easing.type: Easing.OutCubic
                        }
                    }
                }

                Row {
                    id: tabRow
                    x: 3
                    y: 3
                    height: parent.height - 6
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
                        }]

                        delegate: Item {
                            required property var modelData
                            required property int index
                            height: tabRow.height
                            width: tabContent.implicitWidth + 20

                            Row {
                                id: tabContent
                                anchors.centerIn: parent
                                spacing: 6

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: modelData.icon
                                    font.family: "Maple Mono NF"
                                    font.pixelSize: 11
                                    color: island.tab === modelData.id ? Colors.accent : (tabHover.containsMouse ? Colors.fg : Colors.muted)

                                    Behavior on color {
                                        ColorAnimation {
                                            duration: 120
                                        }
                                    }
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: modelData.label
                                    font.pixelSize: 11
                                    font.weight: island.tab === modelData.id ? Font.DemiBold : Font.Medium
                                    color: island.tab === modelData.id ? Colors.fg : (tabHover.containsMouse ? Colors.fg : Colors.muted)

                                    Behavior on color {
                                        ColorAnimation {
                                            duration: 120
                                        }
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
                x: 16
                y: 74
                spacing: 16
                opacity: island.expanded ? 1 : 0
                visible: opacity > 0.01

                Behavior on opacity {
                    NumberAnimation {
                        duration: 160
                    }
                }

                    Column {
                        id: leftCol
                        width: 380
                        spacing: 0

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
                                    radius: 14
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
                                            radius: 12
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
                                                radius: 12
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
                                                radius: 9
                                                color: (island.players.length > 1 && glyphHover.containsMouse) ? Colors.alpha(Colors.accent, "33") : Colors.alpha(Colors.fg, "14")
                                                border.width: 1
                                                border.color: (island.players.length > 1 && glyphHover.containsMouse) ? Colors.alpha(Colors.accent, "55") : Colors.alpha(Colors.fg, "18")

                                                Behavior on color { ColorAnimation { duration: 120 } }

                                                Row {
                                                    id: playerBadgeRow
                                                    anchors.centerIn: parent
                                                    spacing: 5

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: musicCard.glyph
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 9
                                                        color: Colors.accent
                                                    }

                                                    Text {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: musicCard.playerLabel + (island.players.length > 1 ? (" (" + (island.playerIndex + 1) + "/" + island.players.length + ")") : "")
                                                        font.pixelSize: 9
                                                        font.weight: Font.DemiBold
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
                                                font.pixelSize: 13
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
                                                font.pixelSize: 11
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
                                            font.pixelSize: 10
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
                                            font.pixelSize: 10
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
                                            radius: 10
                                            color: island.shuffleOn ? Colors.alpha(Colors.accent, "2e") : (shufBtnHover.containsMouse ? Colors.alpha(Colors.fg, "14") : "transparent")
                                            border.width: 1
                                            border.color: island.shuffleOn ? Colors.alpha(Colors.accent, "4d") : "transparent"

                                            Behavior on color { ColorAnimation { duration: 120 } }

                                            Text {
                                                anchors.centerIn: parent
                                                text: "\uf074"
                                                font.family: "Maple Mono NF"
                                                font.pixelSize: 12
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
                                            radius: 10
                                            color: prevHover.containsMouse ? Colors.alpha(Colors.fg, "16") : "transparent"

                                            Behavior on color { ColorAnimation { duration: 120 } }

                                            Text {
                                                anchors.centerIn: parent
                                                text: "\uf048"
                                                font.family: "Maple Mono NF"
                                                font.pixelSize: 14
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
                                                NumberAnimation {
                                                    duration: 240
                                                    easing.type: Easing.OutBack
                                                }
                                            }

                                            Behavior on color { ColorAnimation { duration: 120 } }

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
                                            radius: 10
                                            color: nextHover.containsMouse ? Colors.alpha(Colors.fg, "16") : "transparent"

                                            Behavior on color { ColorAnimation { duration: 120 } }

                                            Text {
                                                anchors.centerIn: parent
                                                text: "\uf051"
                                                font.family: "Maple Mono NF"
                                                font.pixelSize: 14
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
                                            radius: 10
                                            color: island.loopState > 0 ? Colors.alpha(Colors.accent, "2e") : (loopBtnHover.containsMouse ? Colors.alpha(Colors.fg, "14") : "transparent")
                                            border.width: 1
                                            border.color: island.loopState > 0 ? Colors.alpha(Colors.accent, "4d") : "transparent"

                                            Behavior on color { ColorAnimation { duration: 120 } }

                                            Text {
                                                anchors.centerIn: parent
                                                text: "\uf079"
                                                font.family: "Maple Mono NF"
                                                font.pixelSize: 12
                                                color: island.loopState > 0 ? Colors.accent : (loopBtnHover.containsMouse ? Colors.fg : Colors.muted)
                                            }

                                            Text {
                                                visible: island.loopState === 1
                                                anchors.right: parent.right
                                                anchors.bottom: parent.bottom
                                                anchors.rightMargin: 4
                                                anchors.bottomMargin: 2
                                                text: "1"
                                                font.pixelSize: 8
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

                                Rectangle {
                                    anchors.fill: parent
                                    radius: 14
                                    color: "transparent"
                                    border.width: 1
                                    border.color: Colors.alpha(Colors.accent, "44")
                                }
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
                                                        font.pixelSize: 9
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
                                                        font.pixelSize: 9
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
                                                    radius: 14
                                                    color: Colors.alpha(Colors.fg, "06")
                                                    border.width: 1
                                                    border.color: Colors.alpha(Colors.fg, "12")

                                                    Row {
                                                        anchors.centerIn: parent
                                                        spacing: 10

                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: "\uf001"
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 16
                                                            color: Colors.alpha(Colors.muted, "88")
                                                        }

                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: "Nothing playing"
                                                            color: Colors.muted
                                                            font.pixelSize: 11
                                                        }
                                                    }
                                                }
                                                Rectangle {
                                                    width: parent.width
                                                    height: 1
                                                    color: Colors.alpha(Colors.fg, "14")
                                                }

                                                Text {
                                                    text: "AUDIO"
                                                    color: Colors.muted
                                                    font.pixelSize: 10
                                                    font.weight: Font.DemiBold
                                                    font.letterSpacing: 1.2
                                                }

                                                Item {
                                                    width: parent.width
                                                    height: 22

                                                    Text {
                                                        id: spkIcon
                                                        text: Wp.sinkMuted ? "\uf026" : "\uf028"
                                                        color: Wp.sinkMuted ? Colors.muted : Colors.accent
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 12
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
                                                        font.pixelSize: 11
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
                                                        font.pixelSize: 12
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
                                                        font.pixelSize: 11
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
                                                    radius: 9
                                                    color: outDropHover.containsMouse || island.outOpen ? Colors.alpha(Colors.fg, "12") : Colors.alpha(Colors.fg, "08")
                                                    border.width: 1
                                                    border.color: island.outOpen ? Colors.alpha(Colors.accent, "3d") : Colors.alpha(Colors.fg, "12")

                                                    Behavior on color {
                                                        ColorAnimation {
                                                            duration: 120
                                                        }
                                                    }

                                                    Text {
                                                        id: outBadge
                                                        anchors.left: parent.left
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        width: 28
                                                        text: "OUT"
                                                        color: Colors.accent
                                                        font.pixelSize: 10
                                                        font.weight: Font.DemiBold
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
                                                        font.pixelSize: 11
                                                        elide: Text.ElideRight
                                                    }

                                                    Text {
                                                        id: outChevron
                                                        anchors.right: parent.right
                                                        anchors.rightMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: island.outOpen ? "\u25b4" : "\u25be"
                                                        color: Colors.muted
                                                        font.pixelSize: 11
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
                                                        NumberAnimation {
                                                            duration: 160
                                                            easing.type: Easing.OutCubic
                                                        }
                                                    }

                                                    Behavior on opacity {
                                                        NumberAnimation {
                                                            duration: 140
                                                        }
                                                    }

                                                    Repeater {
                                                        model: Wp.sinks

                                                        delegate: Rectangle {
                                                            required property var modelData
                                                            width: parent.width
                                                            height: 24
                                                            radius: 7
                                                            color: outHover.containsMouse ? Colors.alpha(Colors.fg, "12") : "transparent"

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
                                                                font.pixelSize: 11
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
                                                    radius: 9
                                                    color: inDropHover.containsMouse || island.inOpen ? Colors.alpha(Colors.fg, "12") : Colors.alpha(Colors.fg, "08")
                                                    border.width: 1
                                                    border.color: island.inOpen ? Colors.alpha(Colors.accent, "3d") : Colors.alpha(Colors.fg, "12")

                                                    Behavior on color {
                                                        ColorAnimation {
                                                            duration: 120
                                                        }
                                                    }

                                                    Text {
                                                        id: inBadge
                                                        anchors.left: parent.left
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        width: 28
                                                        text: "IN"
                                                        color: Colors.accent
                                                        font.pixelSize: 10
                                                        font.weight: Font.DemiBold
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
                                                        font.pixelSize: 11
                                                        elide: Text.ElideRight
                                                    }

                                                    Text {
                                                        id: inChevron
                                                        anchors.right: parent.right
                                                        anchors.rightMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: island.inOpen ? "\u25b4" : "\u25be"
                                                        color: Colors.muted
                                                        font.pixelSize: 11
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
                                                        NumberAnimation {
                                                            duration: 160
                                                            easing.type: Easing.OutCubic
                                                        }
                                                    }

                                                    Behavior on opacity {
                                                        NumberAnimation {
                                                            duration: 140
                                                        }
                                                    }

                                                    Repeater {
                                                        model: Wp.sources

                                                        delegate: Rectangle {
                                                            required property var modelData
                                                            width: parent.width
                                                            height: 24
                                                            radius: 7
                                                            color: inHover.containsMouse ? Colors.alpha(Colors.fg, "12") : "transparent"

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
                                                                font.pixelSize: 11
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
                                                    radius: 9
                                                    color: appsDropHover.containsMouse || island.appsOpen ? Colors.alpha(Colors.fg, "12") : Colors.alpha(Colors.fg, "08")
                                                    border.width: 1
                                                    border.color: island.appsOpen ? Colors.alpha(Colors.accent, "3d") : Colors.alpha(Colors.fg, "12")

                                                    Behavior on color { ColorAnimation { duration: 120 } }

                                                    Text {
                                                        id: appsBadge
                                                        anchors.left: parent.left
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        width: 34
                                                        text: "APPS"
                                                        color: Colors.accent
                                                        font.pixelSize: 10
                                                        font.weight: Font.DemiBold
                                                    }

                                                    Text {
                                                        anchors.left: appsBadge.right
                                                        anchors.leftMargin: 6
                                                        anchors.right: appsChevron.left
                                                        anchors.rightMargin: 8
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: Wp.sinkInputs.length === 1 ? Wp.sinkInputs[0].name : (Wp.sinkInputs.length + " active apps")
                                                        color: Colors.fg
                                                        font.pixelSize: 11
                                                        elide: Text.ElideRight
                                                    }

                                                    Text {
                                                        id: appsChevron
                                                        anchors.right: parent.right
                                                        anchors.rightMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: island.appsOpen ? "\u25b4" : "\u25be"
                                                        color: Colors.muted
                                                        font.pixelSize: 11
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

                                                    Behavior on height { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                                                    Behavior on opacity { NumberAnimation { duration: 140 } }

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
                                                                font.pixelSize: 11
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
                                                                    font.pixelSize: 10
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
                                                                font.pixelSize: 10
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

                                                Text {
                                                    visible: island.connView === ""
                                                    text: "CONTROLS"
                                                    color: Colors.muted
                                                    font.pixelSize: 10
                                                    font.weight: Font.DemiBold
                                                    font.letterSpacing: 1.2
                                                }

                                                /* tiles with a clear on/off: click toggles, right click opens the
                                                   options (if any). every other tile opens its view on click */
                                                Row {
                                                    width: parent.width
                                                    spacing: 8
                                                    visible: island.connView === ""

                                                    Rectangle {
                                                        width: (parent.width - 8) / 2
                                                        height: 56
                                                        radius: 14
                                                        color: shell.wifiOn ? (wifiTileHover.containsMouse ? Colors.alpha(Colors.accent, "38") : Colors.alpha(Colors.accent, "28")) : (wifiTileHover.containsMouse ? Colors.alpha(Colors.fg, "12") : Colors.alpha(Colors.fg, "08"))
                                                        border.width: 1
                                                        border.color: shell.wifiOn ? Colors.alpha(Colors.accent, "44") : Colors.alpha(Colors.fg, "12")

                                                        Behavior on color { ColorAnimation { duration: 120 } }
                                                        Behavior on border.color { ColorAnimation { duration: 120 } }

                                                        Text {
                                                            id: wifiIcon
                                                            x: 12
                                                            width: 22
                                                            horizontalAlignment: Text.AlignHCenter
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: "\uf1eb"
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 17
                                                            color: shell.wifiOn ? Colors.accent : Colors.muted
                                                        }

                                                        Column {
                                                            anchors.left: wifiIcon.right
                                                            anchors.leftMargin: 10
                                                            anchors.right: parent.right
                                                            anchors.rightMargin: 12
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            spacing: 2

                                                            Text {
                                                                width: parent.width
                                                                elide: Text.ElideRight
                                                                text: "Wi-Fi"
                                                                font.pixelSize: 11
                                                                font.weight: Font.DemiBold
                                                                color: shell.wifiOn ? Colors.fg : Colors.muted
                                                            }

                                                            Text {
                                                                width: parent.width
                                                                elide: Text.ElideRight
                                                                text: shell.wifiOn ? (shell.wifiSsid.length > 0 ? shell.wifiSsid : "On") : "Off"
                                                                font.pixelSize: 10
                                                                color: Colors.muted
                                                            }
                                                        }

                                                        MouseArea {
                                                            id: wifiTileHover
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                                                            onClicked: (ev) => {
                                                                if (ev.button === Qt.RightButton)
                                                                    island.connView = "wifi"
                                                                else
                                                                    shell.toggleWifiRadio()
                                                            }
                                                        }
                                                    }

                                                    Rectangle {
                                                        width: (parent.width - 8) / 2
                                                        height: 56
                                                        radius: 14
                                                        color: shell.btOn ? (btTileHover.containsMouse ? Colors.alpha(Colors.accent, "38") : Colors.alpha(Colors.accent, "28")) : (btTileHover.containsMouse ? Colors.alpha(Colors.fg, "12") : Colors.alpha(Colors.fg, "08"))
                                                        border.width: 1
                                                        border.color: shell.btOn ? Colors.alpha(Colors.accent, "44") : Colors.alpha(Colors.fg, "12")

                                                        Behavior on color { ColorAnimation { duration: 120 } }
                                                        Behavior on border.color { ColorAnimation { duration: 120 } }

                                                        Text {
                                                            id: btIcon
                                                            x: 12
                                                            width: 22
                                                            horizontalAlignment: Text.AlignHCenter
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: "\uf293"
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 17
                                                            color: shell.btOn ? Colors.accent : Colors.muted
                                                        }

                                                        Column {
                                                            anchors.left: btIcon.right
                                                            anchors.leftMargin: 10
                                                            anchors.right: parent.right
                                                            anchors.rightMargin: 12
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            spacing: 2

                                                            Text {
                                                                width: parent.width
                                                                elide: Text.ElideRight
                                                                text: "Bluetooth"
                                                                font.pixelSize: 11
                                                                font.weight: Font.DemiBold
                                                                color: shell.btOn ? Colors.fg : Colors.muted
                                                            }

                                                            Text {
                                                                width: parent.width
                                                                elide: Text.ElideRight
                                                                text: {
                                                                    if (!shell.btOn)
                                                                        return "Off"
                                                                    const conns = shell.btDevices.filter(d => d.connected)
                                                                    if (conns.length === 1)
                                                                        return conns[0].name
                                                                    if (conns.length > 1)
                                                                        return conns.length + " connected"
                                                                    return "On"
                                                                }
                                                                font.pixelSize: 10
                                                                color: Colors.muted
                                                            }
                                                        }

                                                        MouseArea {
                                                            id: btTileHover
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                                                            onClicked: (ev) => {
                                                                if (ev.button === Qt.RightButton)
                                                                    island.connView = "bt"
                                                                else
                                                                    shell.toggleBtPower()
                                                            }
                                                        }
                                                    }
                                                }


                                                Row {
                                                    width: parent.width
                                                    spacing: 8
                                                    visible: island.connView === ""

                                                    Rectangle {
                                                        width: (parent.width - 8) / 2
                                                        height: 56
                                                        radius: 14
                                                        color: shell.nightLight ? (nlTileHover.containsMouse ? Colors.alpha(Colors.accent, "38") : Colors.alpha(Colors.accent, "28")) : (nlTileHover.containsMouse ? Colors.alpha(Colors.fg, "12") : Colors.alpha(Colors.fg, "08"))
                                                        border.width: 1
                                                        border.color: shell.nightLight ? Colors.alpha(Colors.accent, "44") : Colors.alpha(Colors.fg, "12")

                                                        Behavior on color { ColorAnimation { duration: 120 } }
                                                        Behavior on border.color { ColorAnimation { duration: 120 } }

                                                        Text {
                                                            id: nlIcon
                                                            x: 12
                                                            width: 22
                                                            horizontalAlignment: Text.AlignHCenter
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: "\uf186"
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 17
                                                            color: shell.nightLight ? Colors.accent : Colors.muted
                                                        }

                                                        Column {
                                                            anchors.left: nlIcon.right
                                                            anchors.leftMargin: 10
                                                            anchors.right: parent.right
                                                            anchors.rightMargin: 12
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            spacing: 2

                                                            Text {
                                                                width: parent.width
                                                                elide: Text.ElideRight
                                                                text: "Night Light"
                                                                font.pixelSize: 11
                                                                font.weight: Font.DemiBold
                                                                color: shell.nightLight ? Colors.fg : Colors.muted
                                                            }

                                                            Text {
                                                                width: parent.width
                                                                elide: Text.ElideRight
                                                                text: shell.nightLight ? (shell.nightMode === "auto" ? "Auto" : "On") + " \u00b7 " + shell.nightTemp + "K" : "Off"
                                                                font.pixelSize: 10
                                                                color: Colors.muted
                                                            }
                                                        }

                                                        MouseArea {
                                                            id: nlTileHover
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                                                            onClicked: (ev) => {
                                                                if (ev.button === Qt.RightButton)
                                                                    island.connView = "nightlight"
                                                                else
                                                                    nightLightToggle.running = true
                                                            }
                                                        }
                                                    }

                                                    Rectangle {
                                                        width: (parent.width - 8) / 2
                                                        height: 56
                                                        radius: 14
                                                        color: shell.dnd ? (dndTileHover.containsMouse ? Colors.alpha(Colors.accent, "38") : Colors.alpha(Colors.accent, "28")) : (dndTileHover.containsMouse ? Colors.alpha(Colors.fg, "12") : Colors.alpha(Colors.fg, "08"))
                                                        border.width: 1
                                                        border.color: shell.dnd ? Colors.alpha(Colors.accent, "44") : Colors.alpha(Colors.fg, "12")

                                                        Behavior on color { ColorAnimation { duration: 120 } }
                                                        Behavior on border.color { ColorAnimation { duration: 120 } }

                                                        Text {
                                                            id: dndIcon
                                                            x: 12
                                                            width: 22
                                                            horizontalAlignment: Text.AlignHCenter
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: "\uf1f6"
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 17
                                                            color: shell.dnd ? Colors.accent : Colors.muted
                                                        }

                                                        Column {
                                                            anchors.left: dndIcon.right
                                                            anchors.leftMargin: 10
                                                            anchors.right: parent.right
                                                            anchors.rightMargin: 12
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            spacing: 2

                                                            Text {
                                                                width: parent.width
                                                                elide: Text.ElideRight
                                                                text: "Do Not Disturb"
                                                                font.pixelSize: 11
                                                                font.weight: Font.DemiBold
                                                                color: shell.dnd ? Colors.fg : Colors.muted
                                                            }

                                                            Text {
                                                                width: parent.width
                                                                elide: Text.ElideRight
                                                                text: shell.dnd ? "On" : "Off"
                                                                font.pixelSize: 10
                                                                color: Colors.muted
                                                            }
                                                        }

                                                        MouseArea {
                                                            id: dndTileHover
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: shell.setDnd(!shell.dnd)
                                                        }
                                                    }
                                                }
                                                Row {
                                                    width: parent.width
                                                    spacing: 8
                                                    visible: island.connView === ""

                                                    Rectangle {
                                                        width: (parent.width - 8) / 2
                                                        height: 56
                                                        radius: 14
                                                        color: shell.caffeine ? (caffTileHover.containsMouse ? Colors.alpha(Colors.accent, "38") : Colors.alpha(Colors.accent, "28")) : (caffTileHover.containsMouse ? Colors.alpha(Colors.fg, "12") : Colors.alpha(Colors.fg, "08"))
                                                        border.width: 1
                                                        border.color: shell.caffeine ? Colors.alpha(Colors.accent, "44") : Colors.alpha(Colors.fg, "12")

                                                        Behavior on color { ColorAnimation { duration: 120 } }
                                                        Behavior on border.color { ColorAnimation { duration: 120 } }

                                                        Text {
                                                            id: caffeineIcon
                                                            x: 12
                                                            width: 22
                                                            horizontalAlignment: Text.AlignHCenter
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: "\uf0f4"
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 17
                                                            color: shell.caffeine ? Colors.accent : Colors.muted
                                                        }

                                                        Column {
                                                            anchors.left: caffeineIcon.right
                                                            anchors.leftMargin: 10
                                                            anchors.right: parent.right
                                                            anchors.rightMargin: 12
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            spacing: 2

                                                            Text {
                                                                width: parent.width
                                                                elide: Text.ElideRight
                                                                text: "Caffeine"
                                                                font.pixelSize: 11
                                                                font.weight: Font.DemiBold
                                                                color: shell.caffeine ? Colors.fg : Colors.muted
                                                            }

                                                            Text {
                                                                width: parent.width
                                                                elide: Text.ElideRight
                                                                text: shell.caffeine ? "On" : "Off"
                                                                font.pixelSize: 10
                                                                color: Colors.muted
                                                            }
                                                        }

                                                        MouseArea {
                                                            id: caffTileHover
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: caffeineToggle.running = true
                                                        }
                                                    }

                                                    Rectangle {
                                                        width: (parent.width - 8) / 2
                                                        height: 56
                                                        radius: 14
                                                        color: shell.recording ? (recTileHover.containsMouse ? Colors.alpha(Colors.accent2, "38") : Colors.alpha(Colors.accent2, "28")) : (recTileHover.containsMouse ? Colors.alpha(Colors.fg, "12") : Colors.alpha(Colors.fg, "08"))
                                                        border.width: 1
                                                        border.color: shell.recording ? Colors.alpha(Colors.accent2, "4d") : Colors.alpha(Colors.fg, "12")

                                                        Behavior on color { ColorAnimation { duration: 120 } }
                                                        Behavior on border.color { ColorAnimation { duration: 120 } }

                                                        Text {
                                                            id: recIcon
                                                            x: 12
                                                            width: 22
                                                            horizontalAlignment: Text.AlignHCenter
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: "\uf03d"
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 17
                                                            color: shell.recording ? Colors.accent2 : Colors.muted
                                                        }

                                                        Column {
                                                            anchors.left: recIcon.right
                                                            anchors.leftMargin: 10
                                                            anchors.right: parent.right
                                                            anchors.rightMargin: 12
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            spacing: 2

                                                            Text {
                                                                width: parent.width
                                                                elide: Text.ElideRight
                                                                text: "Screen Recording"
                                                                font.pixelSize: 11
                                                                font.weight: Font.DemiBold
                                                                color: shell.recording ? Colors.fg : Colors.muted
                                                            }

                                                            Text {
                                                                width: parent.width
                                                                elide: Text.ElideRight
                                                                text: shell.recording ? "Recording \u00b7 " + shell.fmtDuration(shell.recordSecs) : "Idle"
                                                                font.pixelSize: 10
                                                                color: shell.recording ? Colors.accent2 : Colors.muted
                                                            }
                                                        }

                                                        MouseArea {
                                                            id: recTileHover
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: island.connView = "recording"
                                                        }
                                                    }
                                                }
                                                Row {
                                                    width: parent.width
                                                    spacing: 8
                                                    visible: island.connView === ""

                                                    Rectangle {
                                                        width: (parent.width - 8) / 2
                                                        height: 56
                                                        radius: 14
                                                        color: shell.timerRemaining > 0 ? (timerTileHover.containsMouse ? Colors.alpha(Colors.accent, "38") : Colors.alpha(Colors.accent, "28")) : (timerTileHover.containsMouse ? Colors.alpha(Colors.fg, "12") : Colors.alpha(Colors.fg, "08"))
                                                        border.width: 1
                                                        border.color: shell.timerRemaining > 0 ? Colors.alpha(Colors.accent, "44") : Colors.alpha(Colors.fg, "12")

                                                        Behavior on color { ColorAnimation { duration: 120 } }
                                                        Behavior on border.color { ColorAnimation { duration: 120 } }

                                                        Text {
                                                            id: timerTileIcon
                                                            x: 12
                                                            width: 22
                                                            horizontalAlignment: Text.AlignHCenter
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: "\uf252"
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 17
                                                            color: shell.timerRemaining > 0 ? Colors.accent : Colors.muted
                                                        }

                                                        Column {
                                                            anchors.left: timerTileIcon.right
                                                            anchors.leftMargin: 10
                                                            anchors.right: parent.right
                                                            anchors.rightMargin: 12
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            spacing: 2

                                                            Text {
                                                                width: parent.width
                                                                elide: Text.ElideRight
                                                                text: "Timer"
                                                                font.pixelSize: 11
                                                                font.weight: Font.DemiBold
                                                                color: shell.timerRemaining > 0 ? Colors.fg : Colors.muted
                                                            }

                                                            Text {
                                                                width: parent.width
                                                                elide: Text.ElideRight
                                                                text: shell.timerRemaining > 0 ? (shell.fmtDuration(shell.timerRemaining) + (shell.timerRunning ? "" : " · Paused")) : "Idle"
                                                                font.pixelSize: 10
                                                                color: shell.timerRemaining > 0 ? Colors.accent : Colors.muted
                                                            }
                                                        }

                                                        MouseArea {
                                                            id: timerTileHover
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: island.connView = "timer"
                                                        }
                                                    }

                                                    Rectangle {
                                                        width: (parent.width - 8) / 2
                                                        height: 56
                                                        radius: 14
                                                        color: capTileHover.containsMouse ? Colors.alpha(Colors.fg, "12") : Colors.alpha(Colors.fg, "08")
                                                        border.width: 1
                                                        border.color: Colors.alpha(Colors.fg, "12")

                                                        Behavior on color { ColorAnimation { duration: 120 } }

                                                        Text {
                                                            id: capTileIcon
                                                            x: 12
                                                            width: 22
                                                            horizontalAlignment: Text.AlignHCenter
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: "\uf030"
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 17
                                                            color: capTileHover.containsMouse ? Colors.accent : Colors.muted
                                                        }

                                                        Column {
                                                            anchors.left: capTileIcon.right
                                                            anchors.leftMargin: 10
                                                            anchors.right: parent.right
                                                            anchors.rightMargin: 12
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            spacing: 2

                                                            Text {
                                                                width: parent.width
                                                                elide: Text.ElideRight
                                                                text: "Capture"
                                                                font.pixelSize: 11
                                                                font.weight: Font.DemiBold
                                                                color: Colors.fg
                                                            }

                                                            Text {
                                                                width: parent.width
                                                                elide: Text.ElideRight
                                                                text: "Shot · Picker"
                                                                font.pixelSize: 10
                                                                color: Colors.muted
                                                            }
                                                        }

                                                        MouseArea {
                                                            id: capTileHover
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: island.connView = "capture"
                                                        }
                                                    }
                                                }

                                                Row {
                                                    width: parent.width
                                                    spacing: 8
                                                    visible: island.connView === ""

                                                    Rectangle {
                                                        width: (parent.width - 8) / 2
                                                        height: 56
                                                        radius: 14
                                                        color: appTileHover.containsMouse ? Colors.alpha(Colors.fg, "12") : Colors.alpha(Colors.fg, "08")
                                                        border.width: 1
                                                        border.color: Colors.alpha(Colors.fg, "12")

                                                        Behavior on color { ColorAnimation { duration: 120 } }

                                                        Text {
                                                            id: appTileIcon
                                                            x: 12
                                                            width: 22
                                                            horizontalAlignment: Text.AlignHCenter
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: "\ue22b"
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 17
                                                            color: appTileHover.containsMouse ? Colors.accent : Colors.muted
                                                        }

                                                        Column {
                                                            anchors.left: appTileIcon.right
                                                            anchors.leftMargin: 10
                                                            anchors.right: parent.right
                                                            anchors.rightMargin: 12
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            spacing: 2

                                                            Text {
                                                                width: parent.width
                                                                elide: Text.ElideRight
                                                                text: "Appearance"
                                                                font.pixelSize: 11
                                                                font.weight: Font.DemiBold
                                                                color: Colors.fg
                                                            }

                                                            Text {
                                                                width: parent.width
                                                                elide: Text.ElideRight
                                                                text: (shell.riceChoice === "auto" ? "Auto" : (shell.riceMode === "light" ? "Light" : "Dark")) + " \u00b7 " + (shell.walCycleEnabled && shell.walCycleMins > 0 ? (shell.walCycleMins >= 60 ? (Math.round(shell.walCycleMins / 60) + "h") : (shell.walCycleMins + "m")) : "Static")
                                                                font.pixelSize: 10
                                                                color: Colors.muted
                                                            }
                                                        }

                                                        MouseArea {
                                                            id: appTileHover
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: {
                                                                walCycleStatusProc.running = true
                                                                if (shell.wallpapers.length === 0)
                                                                    wallpapersProc.running = true
                                                                island.connView = "appearance"
                                                            }
                                                        }
                                                    }

                                                    Rectangle {
                                                        width: (parent.width - 8) / 2
                                                        height: 56
                                                        radius: 14
                                                        color: noteTileHover.containsMouse ? Colors.alpha(Colors.fg, "12") : Colors.alpha(Colors.fg, "08")
                                                        border.width: 1
                                                        border.color: Colors.alpha(Colors.fg, "12")

                                                        Behavior on color { ColorAnimation { duration: 120 } }

                                                        Text {
                                                            id: noteTileIcon
                                                            x: 12
                                                            width: 22
                                                            horizontalAlignment: Text.AlignHCenter
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: "\uf249"
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 17
                                                            color: noteTileHover.containsMouse ? Colors.accent : Colors.muted
                                                        }

                                                        Column {
                                                            anchors.left: noteTileIcon.right
                                                            anchors.leftMargin: 10
                                                            anchors.right: parent.right
                                                            anchors.rightMargin: 12
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            spacing: 2

                                                            Text {
                                                                width: parent.width
                                                                elide: Text.ElideRight
                                                                text: "Scratchpad"
                                                                font.pixelSize: 11
                                                                font.weight: Font.DemiBold
                                                                color: Colors.fg
                                                            }

                                                            Text {
                                                                width: parent.width
                                                                elide: Text.ElideRight
                                                                text: shell.scratchNote.trim().length > 0 ? shell.scratchNote.trim().split("\n")[0] : "Quick note"
                                                                font.pixelSize: 10
                                                                color: Colors.muted
                                                            }
                                                        }

                                                        MouseArea {
                                                            id: noteTileHover
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: island.connView = "notes"
                                                        }
                                                    }
                                                }

                                                Rectangle {
                                                    visible: island.connView === ""
                                                    width: parent.width
                                                    height: 40
                                                    radius: 12
                                                    color: dispTileHover.containsMouse ? Colors.alpha(Colors.fg, "12") : Colors.alpha(Colors.fg, "08")
                                                    border.width: 1
                                                    border.color: Colors.alpha(Colors.fg, "12")

                                                    Behavior on color { ColorAnimation { duration: 120 } }

                                                    Text {
                                                        id: dispTileIcon
                                                        x: 12
                                                        width: 22
                                                        horizontalAlignment: Text.AlignHCenter
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "\uf108"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 14
                                                        color: dispTileHover.containsMouse ? Colors.accent : Colors.muted
                                                    }

                                                    Text {
                                                        anchors.left: dispTileIcon.right
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "Displays"
                                                        font.pixelSize: 11
                                                        font.weight: Font.DemiBold
                                                        color: Colors.fg
                                                    }

                                                    Text {
                                                        anchors.right: parent.right
                                                        anchors.rightMargin: 12
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: Quickshell.screens.length + (Quickshell.screens.length === 1 ? " monitor  \uf054" : " monitors  \uf054")
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 10
                                                        color: Colors.muted
                                                    }

                                                    MouseArea {
                                                        id: dispTileHover
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: {
                                                            displaysProc.running = false
                                                            displaysProc.running = true
                                                            island.connView = "displays"
                                                        }
                                                    }
                                                }

                                                /* Night light subview */
                                                Rectangle {
                                                    visible: island.connView === "nightlight"
                                                    width: parent.width
                                                    height: 32
                                                    radius: 9
                                                    color: nlBackHover.containsMouse ? Colors.alpha(Colors.fg, "0f") : "transparent"

                                                    Behavior on color { ColorAnimation { duration: 120 } }

                                                    Text {
                                                        id: nlBack
                                                        anchors.left: parent.left
                                                        anchors.leftMargin: 8
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "\uf060"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 12
                                                        color: nlBackHover.containsMouse ? Colors.accent : Colors.muted
                                                    }

                                                    Text {
                                                        anchors.left: nlBack.right
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "Night Light"
                                                        font.pixelSize: 11
                                                        font.weight: Font.DemiBold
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
                                                            radius: 8
                                                            color: selected ? Colors.alpha(Colors.accent, "2e") : (nlModeHover.containsMouse ? Colors.alpha(Colors.fg, "12") : Colors.alpha(Colors.fg, "08"))
                                                            border.width: 1
                                                            border.color: selected ? Colors.alpha(Colors.accent, "4d") : Colors.alpha(Colors.fg, "12")

                                                            Behavior on color { ColorAnimation { duration: 120 } }

                                                            Text {
                                                                anchors.centerIn: parent
                                                                text: modelData.label
                                                                font.pixelSize: 10
                                                                font.weight: selected ? Font.DemiBold : Font.Normal
                                                                color: selected ? Colors.accent : Colors.muted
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
                                                        font.pixelSize: 13
                                                        width: 18
                                                        horizontalAlignment: Text.AlignHCenter
                                                        anchors.left: parent.left
                                                        anchors.verticalCenter: parent.verticalCenter
                                                    }

                                                    Text {
                                                        id: nlTempLabel
                                                        text: shell.nightTemp + "K"
                                                        color: Colors.fg
                                                        font.pixelSize: 11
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

                                                /* Appearance subview */
                                                Rectangle {
                                                    visible: island.connView === "appearance"
                                                    width: parent.width
                                                    height: 32
                                                    radius: 9
                                                    color: appearBackHover.containsMouse ? Colors.alpha(Colors.fg, "0f") : "transparent"

                                                    Behavior on color { ColorAnimation { duration: 120 } }

                                                    Text {
                                                        id: appearBack
                                                        anchors.left: parent.left
                                                        anchors.leftMargin: 8
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "\uf060"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 12
                                                        color: appearBackHover.containsMouse ? Colors.accent : Colors.muted
                                                    }

                                                    Text {
                                                        anchors.left: appearBack.right
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "Appearance"
                                                        font.pixelSize: 11
                                                        font.weight: Font.DemiBold
                                                        color: Colors.fg
                                                    }

                                                    MouseArea {
                                                        id: appearBackHover
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: island.connView = ""
                                                    }
                                                }

                                                Row {
                                                    visible: island.connView === "appearance"
                                                    width: parent.width
                                                    spacing: 8

                                                    Repeater {
                                                        model: [
                                                            { id: "dark", label: "Dark", icon: "\uf186" },
                                                            { id: "light", label: "Light", icon: "\uf185" },
                                                            { id: "auto", label: "Auto", icon: "\uf042" }
                                                        ]

                                                        delegate: Rectangle {
                                                            required property var modelData
                                                            readonly property bool active: shell.riceChoice === modelData.id
                                                            width: (settingsTab.width - 16) / 3
                                                            height: 34
                                                            radius: 10
                                                            color: active ? Colors.alpha(Colors.accent, "2c") : (modeBtnHover.containsMouse ? Colors.alpha(Colors.fg, "12") : Colors.alpha(Colors.fg, "08"))
                                                            border.width: 1
                                                            border.color: active ? Colors.alpha(Colors.accent, "4d") : Colors.alpha(Colors.fg, "12")

                                                            Behavior on color { ColorAnimation { duration: 120 } }

                                                            Row {
                                                                anchors.centerIn: parent
                                                                spacing: 7

                                                                Text {
                                                                    anchors.verticalCenter: parent.verticalCenter
                                                                    text: modelData.icon
                                                                    font.family: "Maple Mono NF"
                                                                    font.pixelSize: 12
                                                                    color: active ? Colors.accent : Colors.muted
                                                                }

                                                                Text {
                                                                    anchors.verticalCenter: parent.verticalCenter
                                                                    text: modelData.label
                                                                    font.pixelSize: 11
                                                                    font.weight: Font.DemiBold
                                                                    color: active ? Colors.fg : Colors.muted
                                                                }
                                                            }

                                                            MouseArea {
                                                                id: modeBtnHover
                                                                anchors.fill: parent
                                                                hoverEnabled: true
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: shell.setRiceMode(modelData.id)
                                                            }
                                                        }
                                                    }
                                                }

                                                Item {
                                                    visible: island.connView === "appearance"
                                                    width: parent.width
                                                    height: 20

                                                    Text {
                                                        anchors.left: parent.left
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "WALLPAPER CLOCK"
                                                        color: Colors.muted
                                                        font.pixelSize: 9
                                                        font.weight: Font.DemiBold
                                                        font.letterSpacing: 1.2
                                                    }

                                                    Rectangle {
                                                        anchors.right: parent.right
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        width: shufLbl.implicitWidth + 14
                                                        height: 20
                                                        radius: 8
                                                        color: shufHover.containsMouse ? Colors.alpha(Colors.accent, "2e") : Colors.alpha(Colors.fg, "0a")
                                                        border.width: 1
                                                        border.color: shufHover.containsMouse ? Colors.alpha(Colors.accent, "44") : Colors.alpha(Colors.fg, "14")

                                                        Text {
                                                            id: shufLbl
                                                            anchors.centerIn: parent
                                                            text: "\uf074  Shuffle"
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 9
                                                            color: shufHover.containsMouse ? Colors.accent : Colors.fg
                                                        }

                                                        MouseArea {
                                                            id: shufHover
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: Quickshell.execDetached(["vitrina-walcycle", "next"])
                                                        }
                                                    }
                                                }

                                                Row {
                                                    visible: island.connView === "appearance"
                                                    width: parent.width
                                                    spacing: 6

                                                    Repeater {
                                                        model: [
                                                            { label: "Off", mins: 0 },
                                                            { label: "5m", mins: 5 },
                                                            { label: "15m", mins: 15 },
                                                            { label: "30m", mins: 30 },
                                                            { label: "1h", mins: 60 },
                                                            { label: "2h", mins: 120 }
                                                        ]

                                                        delegate: Rectangle {
                                                            required property var modelData
                                                            readonly property bool selected: (modelData.mins === 0 && (!shell.walCycleEnabled || shell.walCycleMins === 0)) || (shell.walCycleEnabled && shell.walCycleMins === modelData.mins)
                                                            width: (settingsTab.width - 30) / 6
                                                            height: 28
                                                            radius: 8
                                                            color: selected ? Colors.alpha(Colors.accent, "2e") : (cycHover.containsMouse ? Colors.alpha(Colors.fg, "12") : Colors.alpha(Colors.fg, "08"))
                                                            border.width: 1
                                                            border.color: selected ? Colors.alpha(Colors.accent, "4d") : Colors.alpha(Colors.fg, "12")

                                                            Behavior on color { ColorAnimation { duration: 120 } }

                                                            Text {
                                                                anchors.centerIn: parent
                                                                text: modelData.label
                                                                font.pixelSize: 10
                                                                font.weight: selected ? Font.DemiBold : Font.Normal
                                                                color: selected ? Colors.accent : Colors.muted
                                                            }

                                                            MouseArea {
                                                                id: cycHover
                                                                anchors.fill: parent
                                                                hoverEnabled: true
                                                                cursorShape: Qt.PointingHandCursor
                                                                onClicked: shell.setWalCycle(modelData.mins)
                                                            }
                                                        }
                                                    }
                                                }

                                                Text {
                                                    visible: island.connView === "appearance"
                                                    text: "WALLPAPERS"
                                                    color: Colors.muted
                                                    font.pixelSize: 9
                                                    font.weight: Font.DemiBold
                                                    font.letterSpacing: 1.2
                                                }

                                                Item {
                                                    id: wallViewport
                                                    visible: island.connView === "appearance"
                                                    width: parent.width
                                                    height: 186
                                                    readonly property bool scrollable: wallFlick.contentHeight > wallFlick.height
                                                    readonly property real maxScrollY: Math.max(0, wallFlick.contentHeight - wallFlick.height)

                                                    Flickable {
                                                        id: wallFlick
                                                        anchors.fill: parent
                                                        contentHeight: wallGrid.implicitHeight
                                                        contentWidth: width
                                                        clip: true
                                                        boundsBehavior: Flickable.StopAtBounds
                                                        interactive: wallViewport.scrollable

                                                        WheelHandler {
                                                            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                                                            onWheel: (event) => {
                                                                if (!wallViewport.scrollable)
                                                                    return
                                                                const d = event.pixelDelta.y !== 0 ? event.pixelDelta.y * 1.6 : (event.angleDelta.y / 120) * 100
                                                                wallFlick.contentY = Math.max(0, Math.min(wallViewport.maxScrollY, wallFlick.contentY - d))
                                                                event.accepted = true
                                                            }
                                                        }

                                                        Grid {
                                                            id: wallGrid
                                                            width: wallFlick.width - (wallViewport.scrollable ? 10 : 0)
                                                            columns: 3
                                                            spacing: 6

                                                            Repeater {
                                                                model: island.connView === "appearance" ? shell.wallpapers : []

                                                                delegate: ClippingRectangle {
                                                                    required property string modelData
                                                                    width: (wallGrid.width - 12) / 3
                                                                    height: 62
                                                                    radius: 9
                                                                    color: Colors.alpha(Colors.fg, "0a")

                                                                    Image {
                                                                        anchors.fill: parent
                                                                        source: "file://" + modelData
                                                                        sourceSize: Qt.size(160, 100)
                                                                        fillMode: Image.PreserveAspectCrop
                                                                        asynchronous: true
                                                                    }

                                                                    Rectangle {
                                                                        anchors.fill: parent
                                                                        radius: 9
                                                                        color: "transparent"
                                                                        border.width: wallThumbHover.containsMouse ? 2 : 1
                                                                        border.color: wallThumbHover.containsMouse ? Colors.accent : Colors.alpha(Colors.fg, "18")
                                                                    }

                                                                    MouseArea {
                                                                        id: wallThumbHover
                                                                        anchors.fill: parent
                                                                        hoverEnabled: true
                                                                        cursorShape: Qt.PointingHandCursor
                                                                        onClicked: shell.applyWallpaper(modelData)
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }

                                                    Rectangle {
                                                        id: wallScrollTrack
                                                        visible: wallViewport.scrollable
                                                        anchors.top: parent.top
                                                        anchors.bottom: parent.bottom
                                                        anchors.right: parent.right
                                                        width: 4
                                                        radius: 2
                                                        color: Colors.alpha(Colors.fg, "0e")

                                                        readonly property real thumbH: Math.max(24, (wallFlick.height / Math.max(1, wallFlick.contentHeight)) * height)
                                                        readonly property real scrollRatio: wallViewport.maxScrollY > 0 ? Math.max(0, Math.min(1, wallFlick.contentY / wallViewport.maxScrollY)) : 0

                                                        Rectangle {
                                                            width: parent.width
                                                            height: wallScrollTrack.thumbH
                                                            y: wallScrollTrack.scrollRatio * (wallScrollTrack.height - height)
                                                            radius: 2
                                                            color: (wallScrollMouse.containsMouse || wallScrollMouse.pressed) ? Colors.alpha(Colors.accent, "aa") : Colors.alpha(Colors.fg, "3d")

                                                            Behavior on color { ColorAnimation { duration: 120 } }
                                                        }

                                                        MouseArea {
                                                            id: wallScrollMouse
                                                            anchors.fill: parent
                                                            anchors.leftMargin: -4
                                                            anchors.rightMargin: -2
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor

                                                            function jumpTo(my) {
                                                                const range = Math.max(1, wallScrollTrack.height - wallScrollTrack.thumbH)
                                                                const ratio = Math.max(0, Math.min(1, (my - wallScrollTrack.thumbH / 2) / range))
                                                                wallFlick.contentY = ratio * wallViewport.maxScrollY
                                                            }

                                                            onPressed: (mouse) => jumpTo(mouse.y)
                                                            onPositionChanged: (mouse) => {
                                                                if (pressed)
                                                                    jumpTo(mouse.y)
                                                            }
                                                        }
                                                    }
                                                }

                                                /* Scratchpad subview */
                                                Rectangle {
                                                    visible: island.connView === "notes"
                                                    width: parent.width
                                                    height: 32
                                                    radius: 9
                                                    color: notesBackHover.containsMouse ? Colors.alpha(Colors.fg, "0f") : "transparent"

                                                    Behavior on color { ColorAnimation { duration: 120 } }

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
                                                        font.pixelSize: 12
                                                        color: notesBackHover.containsMouse ? Colors.accent : Colors.muted
                                                    }

                                                    Text {
                                                        anchors.left: notesBack.right
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "Scratchpad"
                                                        font.pixelSize: 11
                                                        font.weight: Font.DemiBold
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
                                                        radius: 8
                                                        color: noteClrHover.containsMouse ? Colors.alpha(Colors.accent2, "2e") : Colors.alpha(Colors.fg, "0a")

                                                        Text {
                                                            id: noteClrLbl
                                                            anchors.centerIn: parent
                                                            text: "Clear"
                                                            font.pixelSize: 10
                                                            color: noteClrHover.containsMouse ? Colors.accent2 : Colors.muted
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
                                                    radius: 12
                                                    color: Colors.alpha(Colors.fg, "08")
                                                    border.width: 1
                                                    border.color: scratchEdit.activeFocus ? Colors.alpha(Colors.accent, "4d") : Colors.alpha(Colors.fg, "14")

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
                                                            font.pixelSize: 11
                                                        }

                                                        TextEdit {
                                                            id: scratchEdit
                                                            width: scratchFlick.width
                                                            height: Math.max(scratchFlick.height, implicitHeight)
                                                            text: shell.scratchNote
                                                            color: Colors.fg
                                                            selectionColor: Colors.accent
                                                            selectedTextColor: Colors.bg
                                                            font.pixelSize: 11
                                                            wrapMode: TextEdit.Wrap
                                                            selectByMouse: true
                                                            onTextChanged: shell.updateScratchNote(text)
                                                        }
                                                    }
                                                }

                                                /* Displays subview */
                                                Rectangle {
                                                    visible: island.connView === "displays"
                                                    width: parent.width
                                                    height: 32
                                                    radius: 9
                                                    color: dispBackHover.containsMouse ? Colors.alpha(Colors.fg, "0f") : "transparent"

                                                    Behavior on color { ColorAnimation { duration: 120 } }

                                                    Text {
                                                        id: dispBack
                                                        anchors.left: parent.left
                                                        anchors.leftMargin: 8
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "\uf060"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 12
                                                        color: dispBackHover.containsMouse ? Colors.accent : Colors.muted
                                                    }

                                                    Text {
                                                        anchors.left: dispBack.right
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "Displays"
                                                        font.pixelSize: 11
                                                        font.weight: Font.DemiBold
                                                        color: Colors.fg
                                                    }

                                                    MouseArea {
                                                        id: dispBackHover
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: island.connView = ""
                                                    }
                                                }

                                                Column {
                                                    visible: island.connView === "displays"
                                                    width: parent.width
                                                    spacing: 8

                                                    Repeater {
                                                        model: shell.displaysList

                                                        delegate: Rectangle {
                                                            required property var modelData
                                                            width: parent.width
                                                            height: 54
                                                            radius: 12
                                                            color: Colors.alpha(Colors.fg, "08")
                                                            border.width: 1
                                                            border.color: modelData.isMain ? Colors.alpha(Colors.accent, "44") : Colors.alpha(Colors.fg, "12")

                                                            Column {
                                                                anchors.left: parent.left
                                                                anchors.leftMargin: 12
                                                                anchors.right: parent.right
                                                                anchors.rightMargin: 12
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                spacing: 3

                                                                Row {
                                                                    width: parent.width
                                                                    spacing: 8

                                                                    Text {
                                                                        anchors.verticalCenter: parent.verticalCenter
                                                                        text: modelData.name
                                                                        font.pixelSize: 11
                                                                        font.weight: Font.DemiBold
                                                                        color: modelData.isMain ? Colors.accent : Colors.fg
                                                                    }

                                                                    Rectangle {
                                                                        visible: modelData.isMain
                                                                        width: primLbl.implicitWidth + 10
                                                                        height: 15
                                                                        radius: 7.5
                                                                        color: Colors.alpha(Colors.accent, "24")
                                                                        anchors.verticalCenter: parent.verticalCenter

                                                                        Text {
                                                                            id: primLbl
                                                                            anchors.centerIn: parent
                                                                            text: "Primary"
                                                                            font.pixelSize: 9
                                                                            font.weight: Font.DemiBold
                                                                            color: Colors.accent
                                                                        }
                                                                    }

                                                                    Text {
                                                                        anchors.verticalCenter: parent.verticalCenter
                                                                        text: modelData.model
                                                                        font.pixelSize: 10
                                                                        color: Colors.muted
                                                                        elide: Text.ElideRight
                                                                    }
                                                                }

                                                                Text {
                                                                    width: parent.width
                                                                    text: modelData.res + (modelData.scale.length > 0 ? "  \u00b7  " + modelData.scale : "") + (modelData.transform.length > 0 ? "  \u00b7  " + modelData.transform + "\u00b0" : "")
                                                                    font.family: "Maple Mono NF"
                                                                    font.pixelSize: 10
                                                                    color: Colors.muted
                                                                    elide: Text.ElideRight
                                                                }
                                                            }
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
                                                        text: "DISPLAY"
                                                        color: Colors.muted
                                                        font.pixelSize: 10
                                                        font.weight: Font.DemiBold
                                                        font.letterSpacing: 1.2
                                                    }

                                                    Item {
                                                        width: parent.width
                                                        height: 22

                                                        Text {
                                                            id: brightIcon
                                                            text: "\uf185"
                                                            color: Colors.accent
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 13
                                                            width: 18
                                                            horizontalAlignment: Text.AlignHCenter
                                                            anchors.left: parent.left
                                                            anchors.verticalCenter: parent.verticalCenter
                                                        }

                                                        Text {
                                                            id: brightPct
                                                            text: Math.round(shell.brightVal * 100) + "%"
                                                            color: Colors.fg
                                                            font.pixelSize: 11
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
                                                    radius: 9
                                                    color: timerBackHover.containsMouse ? Colors.alpha(Colors.fg, "0f") : "transparent"

                                                    Behavior on color { ColorAnimation { duration: 120 } }

                                                    Text {
                                                        id: timerBack
                                                        anchors.left: parent.left
                                                        anchors.leftMargin: 8
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "\uf060"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 12
                                                        color: timerBackHover.containsMouse ? Colors.accent : Colors.muted

                                                        Behavior on color { ColorAnimation { duration: 120 } }
                                                    }

                                                    Text {
                                                        anchors.left: timerBack.right
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "Timer"
                                                        font.pixelSize: 11
                                                        font.weight: Font.DemiBold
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
                                                    radius: 12
                                                    color: Colors.alpha(Colors.fg, "08")
                                                    border.width: 1
                                                    border.color: shell.timerRemaining > 0 ? Colors.alpha(Colors.accent, "44") : Colors.alpha(Colors.fg, "12")

                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: shell.timerRemaining > 0 ? shell.fmtDuration(shell.timerRemaining) : "00:00"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 24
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
                                                            radius: 10
                                                            color: presetHover.containsMouse ? Colors.alpha(Colors.accent, "2e") : Colors.alpha(Colors.fg, "0a")
                                                            border.width: 1
                                                            border.color: presetHover.containsMouse ? Colors.alpha(Colors.accent, "4d") : Colors.alpha(Colors.fg, "14")

                                                            Behavior on color { ColorAnimation { duration: 120 } }

                                                            Text {
                                                                anchors.centerIn: parent
                                                                text: modelData.label
                                                                font.pixelSize: 11
                                                                font.weight: Font.DemiBold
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
                                                        radius: 10
                                                        color: Colors.alpha(Colors.accent, "28")
                                                        border.width: 1
                                                        border.color: Colors.alpha(Colors.accent, "4d")

                                                        Text {
                                                            anchors.centerIn: parent
                                                            text: shell.timerRunning ? "\uf04c  Pause" : "\uf04b  Resume"
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 11
                                                            color: Colors.accent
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
                                                        radius: 10
                                                        color: Colors.alpha(Colors.fg, "0a")
                                                        border.width: 1
                                                        border.color: Colors.alpha(Colors.fg, "18")

                                                        Text {
                                                            anchors.centerIn: parent
                                                            text: "\uf00d  Cancel"
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 11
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
                                                    radius: 9
                                                    color: capBackHover.containsMouse ? Colors.alpha(Colors.fg, "0f") : "transparent"

                                                    Behavior on color { ColorAnimation { duration: 120 } }

                                                    Text {
                                                        id: capBack
                                                        anchors.left: parent.left
                                                        anchors.leftMargin: 8
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "\uf060"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 12
                                                        color: capBackHover.containsMouse ? Colors.accent : Colors.muted

                                                        Behavior on color { ColorAnimation { duration: 120 } }
                                                    }

                                                    Text {
                                                        anchors.left: capBack.right
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "Capture"
                                                        font.pixelSize: 11
                                                        font.weight: Font.DemiBold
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
                                                            radius: 14
                                                            color: capActHover.containsMouse ? Colors.alpha(Colors.accent, "28") : Colors.alpha(Colors.fg, "08")
                                                            border.width: 1
                                                            border.color: capActHover.containsMouse ? Colors.alpha(Colors.accent, "44") : Colors.alpha(Colors.fg, "12")

                                                            Behavior on color { ColorAnimation { duration: 120 } }
                                                            Behavior on border.color { ColorAnimation { duration: 120 } }

                                                            Text {
                                                                id: capActIcon
                                                                x: 12
                                                                width: 22
                                                                horizontalAlignment: Text.AlignHCenter
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: modelData.icon
                                                                font.family: "Maple Mono NF"
                                                                font.pixelSize: 16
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
                                                                    font.pixelSize: 11
                                                                    font.weight: Font.DemiBold
                                                                    color: Colors.fg
                                                                }

                                                                Text {
                                                                    width: parent.width
                                                                    elide: Text.ElideRight
                                                                    text: modelData.sub
                                                                    font.pixelSize: 10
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
                                                    radius: 9
                                                    color: recBackHover.containsMouse ? Colors.alpha(Colors.fg, "0f") : "transparent"

                                                    Behavior on color { ColorAnimation { duration: 120 } }

                                                    Text {
                                                        id: recBack
                                                        anchors.left: parent.left
                                                        anchors.leftMargin: 8
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "\uf060"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 12
                                                        color: recBackHover.containsMouse ? Colors.accent : Colors.muted

                                                        Behavior on color { ColorAnimation { duration: 120 } }
                                                    }

                                                    Text {
                                                        anchors.left: recBack.right
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "Screen Recording"
                                                        font.pixelSize: 11
                                                        font.weight: Font.DemiBold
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
                                                    radius: 12
                                                    color: Colors.alpha(Colors.fg, "0a")
                                                    border.width: 1
                                                    border.color: shell.recording ? Colors.alpha(Colors.accent2, "66") : Colors.alpha(Colors.fg, "14")

                                                    Rectangle {
                                                        id: recDot
                                                        x: 12
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        width: 10
                                                        height: 10
                                                        radius: 5
                                                        color: shell.recording ? Colors.accent2 : Colors.alpha(Colors.muted, "55")
                                                    }

                                                    Column {
                                                        anchors.left: recDot.right
                                                        anchors.leftMargin: 12
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        spacing: 2

                                                        Text {
                                                            text: shell.recording ? "Recording" : "Idle"
                                                            font.pixelSize: 12
                                                            font.weight: Font.DemiBold
                                                            color: shell.recording ? Colors.accent2 : Colors.muted
                                                        }

                                                        Text {
                                                            text: shell.fmtDuration(shell.recordSecs)
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 16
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
                                                        font.pixelSize: 9
                                                        color: Colors.muted
                                                    }
                                                }
                                                Rectangle {
                                                    visible: island.connView === "recording" && !shell.recording
                                                    width: parent.width
                                                    height: 36
                                                    radius: 10
                                                    color: shell.recordMic ? Colors.alpha(Colors.accent, "22") : Colors.alpha(Colors.fg, "08")
                                                    border.width: 1
                                                    border.color: shell.recordMic ? Colors.alpha(Colors.accent, "44") : Colors.alpha(Colors.fg, "12")

                                                    Text {
                                                        id: recMicIcon
                                                        x: 12
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "\uf130"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 13
                                                        color: shell.recordMic ? Colors.accent : Colors.muted
                                                    }

                                                    Text {
                                                        anchors.left: recMicIcon.right
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "Microphone"
                                                        font.pixelSize: 11
                                                        color: shell.recordMic ? Colors.fg : Colors.muted
                                                    }

                                                    Text {
                                                        anchors.right: parent.right
                                                        anchors.rightMargin: 12
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: shell.recordMic ? "On" : "Off"
                                                        font.pixelSize: 10
                                                        color: shell.recordMic ? Colors.accent : Colors.muted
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
                                                    radius: 12
                                                    color: shell.recording ? Colors.alpha(Colors.accent2, "33") : Colors.alpha(Colors.accent, "33")
                                                    border.width: 1
                                                    border.color: shell.recording ? Colors.alpha(Colors.accent2, "66") : Colors.alpha(Colors.accent, "66")

                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: shell.recording ? "\uf04d  Stop recording" : "\uf111  Start recording"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 12
                                                        color: shell.recording ? Colors.accent2 : Colors.accent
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
                                                    radius: 9
                                                    color: wifiBackHover.containsMouse ? Colors.alpha(Colors.fg, "0f") : "transparent"

                                                    Behavior on color { ColorAnimation { duration: 120 } }

                                                    MouseArea {
                                                        id: wifiBackHover
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: {
                                                            island.pendingSsid = ""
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
                                                        font.pixelSize: 12
                                                        color: wifiBackHover.containsMouse ? Colors.accent : Colors.muted

                                                        Behavior on color { ColorAnimation { duration: 120 } }
                                                    }

                                                    Text {
                                                        anchors.left: wifiBack.right
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "Wi-Fi"
                                                        font.pixelSize: 11
                                                        font.weight: Font.DemiBold
                                                        color: Colors.fg
                                                    }

                                                    Rectangle {
                                                        anchors.right: parent.right
                                                        anchors.rightMargin: 4
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        z: 1
                                                        width: wifiToggleLbl.implicitWidth + 16
                                                        height: 22
                                                        radius: 11
                                                        color: shell.wifiOn ? Colors.alpha(Colors.accent, "28") : Colors.alpha(Colors.fg, "0c")
                                                        border.width: 1
                                                        border.color: shell.wifiOn ? Colors.alpha(Colors.accent, "44") : Colors.alpha(Colors.fg, "18")

                                                        Text {
                                                            id: wifiToggleLbl
                                                            anchors.centerIn: parent
                                                            text: shell.wifiOn ? "On" : "Off"
                                                            font.pixelSize: 10
                                                            font.weight: Font.DemiBold
                                                            color: shell.wifiOn ? Colors.accent : Colors.muted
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
                                                text: "WIFI NETWORKS"
                                                color: Colors.muted
                                                font.pixelSize: 9
                                                font.weight: Font.DemiBold
                                                font.letterSpacing: 1.2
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
                                                            radius: 7
                                                            color: wHover.containsMouse ? Colors.alpha(Colors.fg, "12") : "transparent"

                                                            Text {
                                                                id: wSig
                                                                x: 4
                                                                width: 52
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: modelData.signal
                                                                font.family: "Maple Mono NF"
                                                                font.pixelSize: 9
                                                                color: modelData.connected ? Colors.accent : Colors.muted
                                                            }

                                                            Text {
                                                                anchors.left: wSig.right
                                                                anchors.leftMargin: 4
                                                                anchors.right: wLock.left
                                                                anchors.rightMargin: 6
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: modelData.ssid
                                                                font.pixelSize: 10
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
                                                                font.pixelSize: 9
                                                                color: Colors.muted
                                                            }

                                                            Text {
                                                                id: wCheck
                                                                anchors.right: parent.right
                                                                anchors.rightMargin: 6
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: modelData.connected ? "\uf00c" : ""
                                                                font.family: "Maple Mono NF"
                                                                font.pixelSize: 9
                                                                color: Colors.accent
                                                            }

                                                            MouseArea {
                                                                id: wHover
                                                                anchors.fill: parent
                                                                hoverEnabled: true
                                                                onClicked: {
                                                                    if (modelData.connected) {
                                                                        shell.wifiDisconnect()
                                                                    } else if (modelData.secured) {
                                                                        island.pendingSsid = modelData.ssid
                                                                        pwInput.forceActiveFocus()
                                                                    } else {
                                                                        shell.wifiConnect(modelData.ssid, "")
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }
                                                }

                                                Rectangle {
                                                    visible: island.connView === "wifi" && island.pendingSsid.length > 0
                                                    width: parent.width
                                                    height: 30
                                                    radius: 8
                                                    color: Colors.alpha(Colors.fg, "0a")
                                                    border.width: 1
                                                    border.color: Colors.alpha(Colors.accent, "44")

                                                    Text {
                                                        id: pwBack
                                                        anchors.left: parent.left
                                                        anchors.leftMargin: 8
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "\uf060"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 11
                                                        color: pwBackHover.containsMouse ? Colors.accent : Colors.muted

                                                        MouseArea {
                                                            id: pwBackHover
                                                            anchors.fill: parent
                                                            anchors.margins: -6
                                                            hoverEnabled: true
                                                            onClicked: {
                                                                island.pendingSsid = ""
                                                                pwInput.text = ""
                                                            }
                                                        }
                                                    }

                                                    Text {
                                                        anchors.left: pwInput.left
                                                        anchors.verticalCenter: pwInput.verticalCenter
                                                        visible: pwInput.text.length === 0
                                                        text: "Password for " + island.pendingSsid
                                                        font.pixelSize: 11
                                                        color: Colors.muted
                                                        elide: Text.ElideRight
                                                        width: pwInput.width
                                                    }

                                                    TextInput {
                                                        id: pwInput
                                                        anchors.left: pwBack.right
                                                        anchors.leftMargin: 10
                                                        anchors.right: pwGo.left
                                                        anchors.rightMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        height: 20
                                                        verticalAlignment: TextInput.AlignVCenter
                                                        echoMode: TextInput.Password
                                                        font.pixelSize: 11
                                                        color: Colors.fg
                                                        clip: true
                                                        selectByMouse: true
                                                        onAccepted: {
                                                            shell.wifiConnect(island.pendingSsid, text)
                                                            island.pendingSsid = ""
                                                            text = ""
                                                        }
                                                    }

                                                    Text {
                                                        id: pwGo
                                                        anchors.right: parent.right
                                                        anchors.rightMargin: 8
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "\uf061"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 11
                                                        color: pwGoHover.containsMouse ? Colors.accent : Colors.muted

                                                        MouseArea {
                                                            id: pwGoHover
                                                            anchors.fill: parent
                                                            anchors.margins: -6
                                                            hoverEnabled: true
                                                            onClicked: {
                                                                shell.wifiConnect(island.pendingSsid, pwInput.text)
                                                                island.pendingSsid = ""
                                                                pwInput.text = ""
                                                            }
                                                        }
                                                    }
                                                }

                                                Rectangle {
                                                    visible: island.connView === "bt"
                                                    width: parent.width
                                                    height: 32
                                                    radius: 9
                                                    color: btBackHover.containsMouse ? Colors.alpha(Colors.fg, "0f") : "transparent"

                                                    Behavior on color { ColorAnimation { duration: 120 } }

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
                                                        font.pixelSize: 12
                                                        color: btBackHover.containsMouse ? Colors.accent : Colors.muted

                                                        Behavior on color { ColorAnimation { duration: 120 } }
                                                    }

                                                    Text {
                                                        anchors.left: btBack.right
                                                        anchors.leftMargin: 10
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: "Bluetooth"
                                                        font.pixelSize: 11
                                                        font.weight: Font.DemiBold
                                                        color: Colors.fg
                                                    }

                                                    Rectangle {
                                                        anchors.right: parent.right
                                                        anchors.rightMargin: 4
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        z: 1
                                                        width: btToggleLbl.implicitWidth + 16
                                                        height: 22
                                                        radius: 11
                                                        color: shell.btOn ? Colors.alpha(Colors.accent, "28") : Colors.alpha(Colors.fg, "0c")
                                                        border.width: 1
                                                        border.color: shell.btOn ? Colors.alpha(Colors.accent, "44") : Colors.alpha(Colors.fg, "18")

                                                        Text {
                                                            id: btToggleLbl
                                                            anchors.centerIn: parent
                                                            text: shell.btOn ? "On" : "Off"
                                                            font.pixelSize: 10
                                                            font.weight: Font.DemiBold
                                                            color: shell.btOn ? Colors.accent : Colors.muted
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
                                                    text: "BLUETOOTH DEVICES"
                                                    color: Colors.muted
                                                    font.pixelSize: 9
                                                    font.weight: Font.DemiBold
                                                    font.letterSpacing: 1.2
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
                                                            radius: 7
                                                            color: bHover.containsMouse ? Colors.alpha(Colors.fg, "12") : "transparent"

                                                            Text {
                                                                id: bIcon
                                                                x: 4
                                                                width: 16
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: modelData.connected ? "\uf293" : "\uf294"
                                                                font.family: "Maple Mono NF"
                                                                font.pixelSize: 10
                                                                color: modelData.connected ? Colors.accent : Colors.muted
                                                            }

                                                            Text {
                                                                anchors.left: bIcon.right
                                                                anchors.leftMargin: 6
                                                                anchors.right: bState.left
                                                                anchors.rightMargin: 6
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: modelData.name
                                                                font.pixelSize: 10
                                                                color: modelData.connected ? Colors.fg : Colors.muted
                                                                elide: Text.ElideRight
                                                            }

                                                            Text {
                                                                id: bState
                                                                anchors.right: parent.right
                                                                anchors.rightMargin: 6
                                                                anchors.verticalCenter: parent.verticalCenter
                                                                text: modelData.connected ? (modelData.battery >= 0 ? ("connected \u00b7 " + modelData.battery + "%") : "connected") : ""
                                                                font.pixelSize: 9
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

                                                Rectangle {
                                                    width: parent.width
                                                    height: 1
                                                    color: Colors.alpha(Colors.fg, "12")
                                                }

                                                Rectangle {
                                                    width: parent.width
                                                    height: 26
                                                    radius: 8
                                                    color: statsHover.containsMouse ? Colors.alpha(Colors.fg, "0f") : "transparent"

                                                    Behavior on color { ColorAnimation { duration: 120 } }

                                                    Row {
                                                        anchors.left: parent.left
                                                        anchors.leftMargin: 6
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        spacing: 8

                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: "\uf201"
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 11
                                                            color: statsHover.containsMouse ? Colors.accent : Colors.muted
                                                        }

                                                        Text {
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: "CPU " + shell.sysCpu + "%  \u00b7  RAM " + shell.sysRam + "%" + (shell.sysTemp !== "-" ? ("  \u00b7  " + shell.sysTemp + "\u00b0C") : "")
                                                            font.family: "Maple Mono NF"
                                                            font.pixelSize: 10
                                                            color: statsHover.containsMouse ? Colors.fg : Colors.muted
                                                        }
                                                    }

                                                    MouseArea {
                                                        id: statsHover
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: {
                                                            island.closeOverlays()
                                                            shell.launchDetached(["kitty", "-e", "sh", "-c", "command -v btop >/dev/null 2>&1 && exec btop || exec top"])
                                                        }
                                                    }
                                                }

                                                Row {
                                                    width: parent.width
                                                    spacing: 6

                                                    Text {
                                                        id: connIcon
                                                        text: "\uf6ff"
                                                        font.family: "Maple Mono NF"
                                                        font.pixelSize: 11
                                                        color: Colors.muted
                                                        anchors.verticalCenter: parent.verticalCenter
                                                    }

                                                    Text {
                                                        text: {
                                                            let t = shell.connDev.length > 0 ? shell.connDev + " \u00b7 " + shell.connAddr : "No connection"
                                                            if (shell.tsIp.length > 0)
                                                                t += " \u00b7 ts " + shell.tsIp
                                                            return t
                                                        }
                                                        font.pixelSize: 10
                                                        color: Colors.muted
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        elide: Text.ElideRight
                                                        width: parent.width - 20
                                                    }
                                                }
                                            }
                        }

                Column {
                    id: rightCol
                    width: 312
                    spacing: 10

                    Item {
                        width: parent.width
                        height: 18

                        Text {
                            text: "NOTIFICATIONS"
                            color: Colors.muted
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                            font.letterSpacing: 1.2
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
                                radius: 8
                                color: Colors.alpha(Colors.accent, "24")
                                anchors.verticalCenter: parent.verticalCenter

                                Text {
                                    id: notifCountText
                                    anchors.centerIn: parent
                                    text: ns.trackedNotifications.values.length
                                    color: Colors.accent
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                }
                            }

                            Text {
                                visible: ns.trackedNotifications.values.length > 0
                                text: "Clear"
                                color: clearHover.containsMouse ? Colors.fg : Colors.muted
                                font.pixelSize: 10
                                font.weight: Font.Medium
                                anchors.verticalCenter: parent.verticalCenter

                                Behavior on color {
                                    ColorAnimation {
                                        duration: 120
                                    }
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
                        height: Math.min(Math.max(notifCol.implicitHeight, 120), island.panelMaxH - cols.y - 16 - 18 - 10)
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
                                        height: ncard.height + (stacked ? 5 : 0)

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
                                            radius: 6
                                            color: Colors.alpha(Colors.fg, "06")
                                            border.width: 1
                                            border.color: Colors.alpha(Colors.fg, "10")
                                        }

                                        Rectangle {
                                            id: ncard
                                            readonly property var notif: ncardWrap.notif
                                            readonly property var extraActions: notif ? notif.actions.filter(a => a.identifier !== "default") : []
                                            property bool vanishing: false
                                            property int vanishDelay: 0
                                            width: parent.width
                                            height: cardCol.implicitHeight + 18
                                            radius: 12
                                            color: ncardHover.containsMouse ? Colors.alpha(Colors.fg, "10") : Colors.alpha(Colors.fg, "08")
                                            border.width: 1
                                            border.color: notif && notif.urgency === 2 ? Colors.alpha(Colors.accent2, "77") : (ncardHover.containsMouse ? Colors.alpha(Colors.fg, "1f") : Colors.alpha(Colors.fg, "12"))
                                            clip: true

                                            Behavior on color { ColorAnimation { duration: 120 } }
                                            Behavior on border.color { ColorAnimation { duration: 120 } }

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
                                                            color: ncard.notif && ncard.notif.urgency === 2 ? Colors.accent2 : Colors.accent
                                                            font.pixelSize: 10
                                                            font.weight: Font.DemiBold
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
                                                            color: stackBadgeHover.containsMouse ? Colors.alpha(Colors.accent, "38") : Colors.alpha(Colors.accent, "22")
                                                            anchors.verticalCenter: parent.verticalCenter

                                                            Text {
                                                                id: stackBadgeText
                                                                anchors.centerIn: parent
                                                                text: ncardWrap.stacked ? ("+" + (ncardWrap.stackCount - 1) + " more") : "Collapse"
                                                                font.pixelSize: 9
                                                                font.weight: Font.DemiBold
                                                                color: Colors.accent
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
                                                            font.pixelSize: 9
                                                            color: (ncard.notif && shell.isAppMuted(ncard.notif.appName)) ? Colors.accent2 : (muteAppHover.containsMouse ? Colors.fg : Colors.alpha(Colors.muted, "99"))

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
                                                            font.pixelSize: 9
                                                            opacity: 0.8
                                                        }
                                                    }
                                                }

                                                Text {
                                                    text: ncard.notif ? ncard.notif.summary : ""
                                                    color: Colors.fg
                                                    font.pixelSize: 11
                                                    font.weight: Font.Medium
                                                    wrapMode: Text.Wrap
                                                    width: parent.width
                                                }

                                                Text {
                                                    visible: ncard.notif && ncard.notif.body.length > 0
                                                    text: ncard.notif ? ncard.notif.body : ""
                                                    color: Colors.muted
                                                    font.pixelSize: 10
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
                                                            radius: 7
                                                            color: actionHover.containsMouse ? Colors.alpha(Colors.accent, "2e") : Colors.alpha(Colors.fg, "0f")
                                                            border.width: 1
                                                            border.color: actionHover.containsMouse ? Colors.alpha(Colors.accent, "4d") : Colors.alpha(Colors.fg, "1c")

                                                            Behavior on color { ColorAnimation { duration: 120 } }

                                                            Text {
                                                                id: actionLabel
                                                                anchors.centerIn: parent
                                                                text: modelData.text
                                                                color: actionHover.containsMouse ? Colors.accent : Colors.fg
                                                                font.pixelSize: 10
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
                                            font.pixelSize: 11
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
                            color: Colors.alpha(Colors.fg, "0e")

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
                                    ColorAnimation {
                                        duration: 120
                                    }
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
            id: wsPill
            x: 8
            y: 2
            width: Math.min(wsRow.width + 20, 184)
            height: 26
            radius: 13
            color: Colors.bg
            border.width: 1
            border.color: Colors.alpha(Colors.accent, "3d")

            MouseArea {
                anchors.fill: parent
            }

            WheelHandler {
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onWheel: (event) => {
                    if (event.angleDelta.y === 0)
                        return
                    shell.stepWorkspace(event.angleDelta.y < 0)
                    event.accepted = true
                }
            }

            Row {
                id: wsRow
                x: 10
                height: parent.height
                spacing: 7

                Repeater {
                    model: mainWs ? mainWs.list : []

                    delegate: Rectangle {
                        required property var modelData
                        width: modelData.active ? 18 : 8
                        height: 8
                        radius: 4
                        anchors.verticalCenter: parent.verticalCenter
                        color: modelData.active ? Colors.accent : (modelData.urgent ? Colors.accent2 : (wsDotHover.containsMouse ? Colors.alpha(Colors.fg, "55") : Colors.alpha(Colors.muted, "44")))
                        border.width: (modelData.active || modelData.urgent) ? 0 : 1
                        border.color: Colors.alpha(Colors.muted, "88")

                        Behavior on width {
                            NumberAnimation {
                                duration: 180
                                easing.type: Easing.OutCubic
                            }
                        }

                        Behavior on color {
                            ColorAnimation {
                                duration: 150
                            }
                        }

                        SequentialAnimation on opacity {
                            running: modelData.urgent && !modelData.active
                            loops: Animation.Infinite
                            NumberAnimation { to: 0.35; duration: 600; easing.type: Easing.InOutSine }
                            NumberAnimation { to: 1.0; duration: 600; easing.type: Easing.InOutSine }
                        }

            MouseArea {
                id: wsDotHover
                anchors.fill: parent
                anchors.margins: -4
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: shell.focusWorkspace(modelData.idx)
            }
        }
    }
}
}

        Rectangle {
            id: appPill
            anchors.left: wsPill.right
            anchors.leftMargin: 6
            y: 2
            visible: shell.activeAppName.length > 0
            width: Math.min(appPillRow.implicitWidth + 18, 196)
            height: 26
            radius: 13
            color: appPillHover.containsMouse ? Colors.alpha(Colors.bg, "f0") : Colors.bg
            border.width: 1
            border.color: appPillHover.containsMouse ? Colors.alpha(Colors.accent, "66") : Colors.alpha(Colors.accent, "3d")
            clip: true

            Behavior on width {
                NumberAnimation {
                    duration: 180
                    easing.type: Easing.OutCubic
                }
            }

            Behavior on border.color {
                ColorAnimation {
                    duration: 120
                }
            }

            Row {
                id: appPillRow
                x: 9
                height: parent.height
                spacing: 6

                IconImage {
                    visible: shell.activeAppIcon.length > 0
                    width: 14
                    height: 14
                    implicitSize: 14
                    anchors.verticalCenter: parent.verticalCenter
                    source: shell.activeAppIcon
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(implicitWidth, 152)
                    text: shell.activeAppName
                    color: Colors.fg
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
            }

            MouseArea {
                id: appPillHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: shell.openLauncher("windows")
            }
        }

        Rectangle {
            id: trayPill
            anchors.right: powerPill.left
            anchors.rightMargin: 6
            y: 2
            width: trayOpen ? (trayMenuHandle !== null ? 252 : 176) : 26
            height: trayOpen ? (trayCol.implicitHeight + 12) : 26
            radius: trayOpen ? 14 : 13
            color: Colors.bg
            border.width: 1
            border.color: Colors.alpha(Colors.accent, "3d")
            clip: true

            Behavior on width {
                NumberAnimation {
                    duration: 200
                    easing.type: Easing.OutCubic
                }
            }

            Behavior on height {
                NumberAnimation {
                    duration: 200
                    easing.type: Easing.OutCubic
                }
            }

            Behavior on radius {
                NumberAnimation {
                    duration: 160
                }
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

            Text {
                id: trayChevron
                anchors.fill: parent
                text: "\uf078"
                font.family: "Maple Mono NF"
                font.pixelSize: 12
                color: trayHover.containsMouse ? Colors.accent2 : Colors.accent
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                rightPadding: 2
                bottomPadding: 2
                visible: !trayOpen

                Behavior on color {
                    ColorAnimation {
                        duration: 120
                    }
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
                    shell.calendarOpen = false
                    island.powerOpen = false
                    island.trayMenuHandle = null
                    island.trayMenuStack = []
                    trayOpen = true
                }
            }

            Column {
                id: trayCol
                x: 6
                y: 6
                width: parent.width - 12
                spacing: 2
                visible: trayOpen
                opacity: trayOpen ? 1 : 0

                Behavior on opacity {
                    NumberAnimation {
                        duration: 140
                    }
                }

                Rectangle {
                    visible: island.trayMenuHandle !== null
                    width: parent.width
                    height: 30
                    radius: 8
                    color: trayMenuBackHover.containsMouse ? Colors.alpha(Colors.fg, "0f") : "transparent"

                    Behavior on color { ColorAnimation { duration: 120 } }

                    Text {
                        id: trayMenuBack
                        anchors.left: parent.left
                        anchors.leftMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: "\uf060"
                        font.family: "Maple Mono NF"
                        font.pixelSize: 11
                        color: trayMenuBackHover.containsMouse ? Colors.accent : Colors.muted

                        Behavior on color { ColorAnimation { duration: 120 } }
                    }

                    Text {
                        anchors.left: trayMenuBack.right
                        anchors.leftMargin: 10
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: island.trayMenuTitle
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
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
                        height: modelData.isSeparator ? 9 : 24
                        radius: 6
                        color: !modelData.isSeparator && tEntryHover.containsMouse ? Colors.alpha(Colors.fg, "12") : "transparent"

                        Rectangle {
                            visible: modelData.isSeparator
                            x: 4
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - 8
                            height: 1
                            color: Colors.alpha(Colors.fg, "1f")
                        }

                        Text {
                            visible: !modelData.isSeparator
                            anchors.left: parent.left
                            anchors.leftMargin: 8
                            anchors.right: parent.right
                            anchors.rightMargin: 16
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.text
                            font.pixelSize: 10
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
                            font.pixelSize: 9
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
                    text: "No tray items"
                    font.pixelSize: 11
                    color: Colors.muted
                }

                Repeater {
                    model: island.trayMenuHandle === null ? SystemTray.items : []

                    delegate: Rectangle {
                        required property var modelData
                        width: parent.width
                        height: 26
                        radius: 7
                        color: tinHover.containsMouse ? Colors.alpha(Colors.fg, "12") : "transparent"

                        Image {
                            id: tinIcon
                            x: 6
                            width: 14
                            height: 14
                            anchors.verticalCenter: parent.verticalCenter
                            source: modelData.icon
                            sourceSize: Qt.size(14, 14)
                            smooth: true
                        }

                        Text {
                            anchors.left: tinIcon.right
                            anchors.leftMargin: 8
                            anchors.right: parent.right
                            anchors.rightMargin: 6
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.title.length > 0 ? modelData.title : modelData.id
                            font.pixelSize: 11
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
                        id: powerPill
                        property string confirmLabel: ""
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        y: 2
                        width: powerOpen ? (confirmLabel.length > 0 ? 184 : 150) : 26
                        height: powerOpen ? (powerCol.implicitHeight + 12) : 26
                        radius: powerOpen ? 14 : 13
                        color: Colors.bg
                        border.width: 1
                        border.color: Colors.alpha(Colors.accent, "3d")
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
                NumberAnimation {
                    duration: 200
                    easing.type: Easing.OutCubic
                }
            }

            Behavior on height {
                NumberAnimation {
                    duration: 200
                    easing.type: Easing.OutCubic
                }
            }

            Behavior on radius {
                NumberAnimation {
                    duration: 160
                }
            }

            Text {
                id: powerIcon
                anchors.fill: parent
                text: "\uf011"
                font.family: "Maple Mono NF"
                font.pixelSize: 12
                color: powerHover.containsMouse ? Colors.accent2 : Colors.accent
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                rightPadding: 4
                visible: !powerOpen

                Behavior on color {
                    ColorAnimation {
                        duration: 120
                    }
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
                    shell.calendarOpen = false
                    trayOpen = false
                    powerOpen = true
                }
            }

            Column {
                id: powerCol
                x: 6
                y: 6
                width: parent.width - 12
                spacing: 2
                visible: powerOpen
                opacity: powerOpen ? 1 : 0

                Behavior on opacity {
                    NumberAnimation {
                        duration: 140
                    }
                }

                Repeater {
                    model: [
                        { icon: "\uf023", label: "Lock", confirm: false, cmd: ["hyprlock", "--grace", "0"] },
                        { icon: "\uf2f5", label: "Logout", confirm: true, cmd: ["niri", "msg", "action", "quit", "--skip-confirmation"] },
                        { icon: "\uf186", label: "Suspend", confirm: false, cmd: ["vitrina-lock-suspend"] },
                        { icon: "\uf021", label: "Reboot", confirm: true, cmd: ["systemctl", "reboot"] },
                        { icon: "\uf011", label: "Shutdown", confirm: true, cmd: ["systemctl", "poweroff"] }
                    ]

                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool armed: powerPill.confirmLabel === modelData.label
                        width: parent.width
                        height: 28
                        radius: 7
                        color: armed ? Colors.alpha(Colors.accent2, "2e") : (pRowHover.containsMouse ? Colors.alpha(Colors.fg, "12") : "transparent")

                        Behavior on color {
                            ColorAnimation {
                                duration: 120
                            }
                        }

                        Text {
                            id: pIcon
                            x: 6
                            width: 16
                            horizontalAlignment: Text.AlignHCenter
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.icon
                            font.family: "Maple Mono NF"
                            font.pixelSize: 11
                            color: armed ? Colors.accent2 : Colors.accent
                        }

                        Text {
                            anchors.left: pIcon.right
                            anchors.leftMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            text: armed ? ("Confirm " + modelData.label + "?") : modelData.label
                            font.pixelSize: 11
                            font.weight: armed ? Font.DemiBold : Font.Normal
                            color: armed ? Colors.accent2 : (pRowHover.containsMouse ? Colors.fg : Colors.muted)

                            Behavior on color {
                                ColorAnimation {
                                    duration: 120
                                }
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
            implicitWidth: 200
            implicitHeight: 30
            exclusiveZone: -1
            color: "transparent"
            mask: Region {
                item: flashHit
            }

            property bool flash: false

            Item {
                id: flashHit
                x: 8
                y: 2
                width: flash ? flashPill.width : 0
                height: flash ? 26 : 0
            }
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
                x: 8
                y: 2
                width: Math.min(flashRow.width + 20, 184)
                height: 26
                radius: 13
                color: Colors.bg
                border.width: 1
                border.color: Colors.alpha(Colors.accent, "3d")
                opacity: flash ? 1 : 0
                visible: opacity > 0.01

                Behavior on opacity {
                    NumberAnimation {
                        duration: 120
                    }
                }

                Row {
                    id: flashRow
                    x: 10
                    height: parent.height
                    spacing: 7

                    Repeater {
                        model: {
                            const st = wsByOutput[wsFlash.modelData.name]
                            return st ? st.list : []
                        }

                        delegate: Rectangle {
                            required property var modelData
                            width: modelData.active ? 18 : 8
                            height: 8
                            radius: 4
                            anchors.verticalCenter: parent.verticalCenter
                            color: modelData.active ? Colors.accent : Colors.alpha(Colors.muted, "44")
                            border.width: modelData.active ? 0 : 1
                            border.color: Colors.alpha(Colors.muted, "88")

                            Behavior on width {
                                NumberAnimation {
                                    duration: 180
                                    easing.type: Easing.OutCubic
                                }
                            }

                            Behavior on color {
                                ColorAnimation {
                                    duration: 150
                                }
                            }
                        }
                    }
                }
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
                anchors.centerIn: parent
                width: shell.osdKind === "toggle" ? Math.max(180, osdToggleRow.implicitWidth + 44) : 232
                height: shell.osdKind === "toggle" ? 50 : 62
                radius: 20
                color: Colors.bg
                border.width: 1
                border.color: Colors.alpha(Colors.accent, "3d")
                opacity: shell.osdVisible ? 1 : 0
                scale: shell.osdVisible ? 1 : 0.94
                visible: opacity > 0.01

                Behavior on opacity {
                    NumberAnimation {
                        duration: 150
                    }
                }

                Behavior on scale {
                    NumberAnimation {
                        duration: 170
                        easing.type: Easing.OutCubic
                    }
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
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        color: shell.osdMuted ? Colors.muted : Colors.fg
                    }
                }

                Row {
                    visible: shell.osdKind !== "toggle"
                    anchors.centerIn: parent
                    spacing: 12

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 24
                        horizontalAlignment: Text.AlignHCenter
                        text: shell.osdKind === "bright" ? "\uf185" : (shell.osdMuted ? "\uf026" : (shell.osdValue > 0.5 ? "\uf028" : "\uf027"))
                        font.family: "Maple Mono NF"
                        font.pixelSize: 20
                        color: shell.osdKind === "bright" ? Colors.accent : (shell.osdMuted ? Colors.muted : Colors.accent)
                    }

                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 7

                        Rectangle {
                            width: 140
                            height: 6
                            radius: 3
                            color: Colors.alpha(Colors.muted, "40")

                            Rectangle {
                                width: Math.round(parent.width * (shell.osdMuted ? 0 : shell.osdValue))
                                height: parent.height
                                radius: 3
                                color: shell.osdKind === "bright" || !shell.osdMuted ? Colors.accent : Colors.muted

                                Behavior on width {
                                    NumberAnimation {
                                        duration: 120
                                    }
                                }
                            }
                        }

                        Text {
                            text: shell.osdMuted ? "Muted" : Math.round(shell.osdValue * 100) + "%"
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                            color: shell.osdMuted ? Colors.muted : Colors.fg
                        }
                    }
                }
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
                    NumberAnimation {
                        duration: 140
                    }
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
                    radius: 22
                    color: Colors.bg
                    border.width: 1
                    border.color: Colors.alpha(Colors.accent, "3d")
                    scale: shell.hotkeysVisible ? 1 : 0.96

                    Behavior on scale {
                        NumberAnimation {
                            duration: 160
                            easing.type: Easing.OutCubic
                        }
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
                                text: "HOTKEYS"
                                font.family: "Maple Mono NF"
                                font.pixelSize: 14
                                font.weight: Font.Bold
                                font.letterSpacing: 2.5
                                color: Colors.accent
                                anchors.verticalCenter: parent.verticalCenter
                            }

                            Rectangle {
                                id: hkTabBar
                                width: hkTabRow.implicitWidth + 6
                                height: 28
                                radius: 10
                                color: Colors.alpha(Colors.fg, "08")
                                border.width: 1
                                border.color: Colors.alpha(Colors.fg, "14")
                                anchors.verticalCenter: parent.verticalCenter

                                Rectangle {
                                    id: hkTabPill
                                    height: 22
                                    radius: 7
                                    y: 3
                                    width: hkTabRepeater.itemAt(hotkeyCard.tabIndex) ? hkTabRepeater.itemAt(hotkeyCard.tabIndex).width : 0
                                    x: hkTabRepeater.itemAt(hotkeyCard.tabIndex) ? hkTabRepeater.itemAt(hotkeyCard.tabIndex).x + 3 : 0
                                    color: Colors.alpha(Colors.accent, "2e")
                                    border.width: 1
                                    border.color: Colors.alpha(Colors.accent, "3d")
                                    Behavior on x { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                                    Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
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
                                                font.pixelSize: 10
                                                font.weight: Font.DemiBold
                                                font.letterSpacing: 1.5
                                                font.capitalization: Font.AllUppercase
                                                color: hotkeyCard.tab === modelData.id ? Colors.accent : (hkTabHover.containsMouse ? Colors.fg : Colors.muted)

                                                Behavior on color {
                                                    ColorAnimation {
                                                        duration: 120
                                                    }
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
                                                radius: 7
                                                color: Colors.alpha(Colors.fg, "10")
                                                border.width: 1
                                                border.color: Colors.alpha(Colors.fg, "22")
                                                width: keyText.implicitWidth + 18
                                                height: 24
                                                anchors.verticalCenter: parent.verticalCenter

                                                Text {
                                                    id: keyText
                                                    anchors.centerIn: parent
                                                    text: modelData.key
                                                    font.family: "Maple Mono NF"
                                                    font.pixelSize: 11
                                                    color: Colors.fg
                                                }
                                            }

                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: modelData.label
                                                font.pixelSize: 12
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
                            font.pixelSize: 10
                            color: Colors.muted
                            opacity: 0.8
                        }
                    }
                }
            }
        }
    }

    Variants {
        /* fresh layer surface on every open — niri only grants keyboard
           focus to newly mapped layer surfaces, so the launcher must live
           in its own short-lived overlay window rather than the island */
        model: shell.launcherOpen && shell.launcherReady && shell.launcherScreen ? [shell.launcherScreen] : []

        PanelWindow {
            id: launcherWin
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
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
            mask: Region {
                item: outsideArea
            }

            /* click anywhere outside the panel to dismiss */
            MouseArea {
                id: outsideArea
                anchors.fill: parent
                onClicked: shell.closeLauncher()
            }

            Rectangle {
                id: launcherPanel
                property bool shown: false
                property bool closing: shell.launcherClosing
                readonly property int openWidth: 740
                readonly property int openHeight: Math.min(500, launcherWin.height - 80)

                onClosingChanged: launcherPanel.shown = !launcherPanel.closing

                x: (launcherWin.width - launcherPanel.width) / 2
                y: 2
                width: shown ? openWidth : 220
                height: shown ? openHeight : 26
                radius: shown ? 22 : 13
                color: Colors.bg
                border.width: 1
                border.color: Colors.alpha(Colors.accent, "3d")
                /* clip so the panel's content never spills outside the
                   shrinking close overlay while it morphs back to the pill */
                clip: true

                Component.onCompleted: openTimer.restart()

                Timer {
                    id: openTimer
                    interval: 16
                    onTriggered: launcherPanel.shown = true
                }

                Behavior on width {
                    NumberAnimation {
                        duration: 240
                        easing.type: Easing.OutCubic
                    }
                }

                Behavior on height {
                    NumberAnimation {
                        duration: 240
                        easing.type: Easing.OutCubic
                    }
                }

                Behavior on radius {
                    NumberAnimation {
                        duration: 200
                    }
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
                }
            }
        }
    }
}
