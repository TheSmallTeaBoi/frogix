pragma Singleton

import Quickshell
import Quickshell.Io
import QtQuick

Singleton {
    id: root

    property var sinks: []
    property var sources: []
    property var sinkInputs: []
    property string defaultSink: ""
    property string defaultSource: ""
    property real sinkVol: 0
    property bool sinkMuted: false
    property real sourceVol: 0
    property bool sourceMuted: false

    Process {
        id: sub
        command: ["pactl", "subscribe"]
        running: true
        stdout: SplitParser {
            onRead: (line) => {
                const isSink = line.indexOf("on sink ") >= 0
                const isSource = line.indexOf("on source ") >= 0
                const isInput = line.indexOf("on sink-input ") >= 0
                if (!isSink && !isSource && !isInput)
                    return
                if (isInput) {
                    sinkInputsProc.running = true
                    return
                }
                if (line.indexOf("'change'") >= 0) {
                    if (isSink)
                        sinkVolProc.running = true
                    else
                        sourceVolProc.running = true
                } else {
                    statusProc.running = true
                    sinkVolProc.running = true
                    sourceVolProc.running = true
                }
            }
        }
        onExited: subRestart.restart()
    }

    Timer {
        id: subRestart
        interval: 1000
        onTriggered: sub.running = true
    }

    function refresh() {
        statusProc.running = true
        sinkVolProc.running = true
        sourceVolProc.running = true
        sinkInputsProc.running = true
    }

    function apply(args) {
        cmd.running = false
        cmd.command = ["wpctl", ...args]
        cmd.running = true
    }

    function setSinkVolume(v) {
        const clamped = Math.max(0, Math.min(1, v))
        root.sinkVol = clamped
        volCommit.value = clamped
        volCommit.restart()
    }

    function setSourceVolume(v) {
        const clamped = Math.max(0, Math.min(1, v))
        root.sourceVol = clamped
        srcVolCommit.value = clamped
        srcVolCommit.restart()
    }

    function toggleSinkMute() {
        root.sinkMuted = !root.sinkMuted
        apply(["set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"])
    }

    function toggleSourceMute() {
        root.sourceMuted = !root.sourceMuted
        apply(["set-mute", "@DEFAULT_AUDIO_SOURCE@", "toggle"])
    }

    function setDefault(id) {
        apply(["set-default", id])
    }

    function setSinkInputVolume(id, v) {
        const clamped = Math.max(0, Math.min(1, v))
        root.sinkInputs = root.sinkInputs.map(a => a.id === id ? Object.assign({}, a, { vol: clamped }) : a)
        Quickshell.execDetached(["pactl", "set-sink-input-volume", String(id), `${Math.round(clamped * 100)}%`])
    }

    function toggleSinkInputMute(id) {
        root.sinkInputs = root.sinkInputs.map(a => a.id === id ? Object.assign({}, a, { muted: !a.muted }) : a)
        Quickshell.execDetached(["pactl", "set-sink-input-mute", String(id), "toggle"])
    }

    Timer {
        id: volCommit
        interval: 120
        property real value: 0
        onTriggered: root.apply(["set-volume", "@DEFAULT_AUDIO_SINK@", `${Math.round(value * 100)}%`])
    }

    Timer {
        id: srcVolCommit
        interval: 120
        property real value: 0
        onTriggered: root.apply(["set-volume", "@DEFAULT_AUDIO_SOURCE@", `${Math.round(value * 100)}%`])
    }

    Process {
        id: statusProc
        command: ["wpctl", "status"]
        stdout: StdioCollector {
            onStreamFinished: {
                const lines = this.text.split("\n")
                const sinks = []
                const sources = []
                let section = ""
                for (let i = 0; i < lines.length; i++) {
                    const line = lines[i]
                    if (line.includes("Sinks:")) {
                        section = "sink"
                        continue
                    }
                    if (line.includes("Sources:")) {
                        section = "source"
                        continue
                    }
                    if (line.includes("Video") || line.includes("Stream Outputs") || line.includes("Stream Inputs") || line.includes("Settings")) {
                        section = ""
                        continue
                    }
                    const m = line.match(/(\*?)\s*(\d+)\.\s+(.+?)\s+\[vol:\s*([\d.]+)(?:\s+MUTED)?\]/)
                    if (!m)
                        continue
                    const isDefault = m[1] === "*"
                    const entry = {
                        id: m[2],
                        name: m[3],
                        vol: parseFloat(m[4]),
                        def: isDefault
                    }
                    if (section === "sink") {
                        sinks.push(entry)
                        if (isDefault)
                            root.defaultSink = m[2]
                    } else if (section === "source") {
                        sources.push(entry)
                        if (isDefault)
                            root.defaultSource = m[2]
                    }
                }
                root.sinks = sinks
                root.sources = sources
            }
        }
    }

    Process {
        id: sinkVolProc
        command: ["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"]
        stdout: StdioCollector {
            onStreamFinished: {
                const m = this.text.match(/Volume:\s*([\d.]+)(\s*\[MUTED\])?/)
                if (m) {
                    root.sinkVol = parseFloat(m[1])
                    root.sinkMuted = Boolean(m[2])
                }
            }
        }
    }

    Process {
        id: sourceVolProc
        command: ["wpctl", "get-volume", "@DEFAULT_AUDIO_SOURCE@"]
        stdout: StdioCollector {
            onStreamFinished: {
                const m = this.text.match(/Volume:\s*([\d.]+)(\s*\[MUTED\])?/)
                if (m) {
                    root.sourceVol = parseFloat(m[1])
                    root.sourceMuted = Boolean(m[2])
                }
            }
        }
    }

    Process {
        id: sinkInputsProc
        command: ["pactl", "list", "sink-inputs"]
        stdout: StdioCollector {
            onStreamFinished: {
                const blocks = this.text.split(/Sink Input #/)
                const apps = []
                for (let i = 1; i < blocks.length; i++) {
                    const b = blocks[i]
                    const idM = b.match(/^(\d+)/)
                    if (!idM)
                        continue
                    const muteM = b.match(/Mute:\s*(yes|no)/)
                    const volM = b.match(/Volume:[^\n]*?(\d+)%/)
                    const appM = b.match(/application\.name\s*=\s*"([^"]+)"/)
                    const nodeM = b.match(/node\.name\s*=\s*"([^"]+)"/)
                    const name = appM ? appM[1] : (nodeM ? nodeM[1] : `Stream ${idM[1]}`)
                    if (name.startsWith("ee_soe_") || name === "Output Level Meter" || name === "Spectrum")
                        continue
                    apps.push({
                        id: idM[1],
                        name: name,
                        vol: volM ? Math.min(1, parseInt(volM[1], 10) / 100) : 1,
                        muted: muteM ? muteM[1] === "yes" : false
                    })
                }
                root.sinkInputs = apps
            }
        }
    }

    Process {
        id: cmd
        onExited: root.refresh()
    }

    Component.onCompleted: root.refresh()
}
