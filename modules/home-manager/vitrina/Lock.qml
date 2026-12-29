//@ pragma Env QS_NO_RELOAD_POPUP=1

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Pam
import "."

/* The lock screen. Its own quickshell instance, started by vitrina-lock, so a
   crash or restart of the shell never touches it.

   A session lock hides everything, so nothing can be animated across it.
   Locking therefore grows the lock screen over the desktop in an ordinary
   overlay and locks once it covers everything; unlocking puts the same overlay
   back, unlocks underneath it and shrinks it away from the live desktop.

   Anything that goes wrong exits non-zero, and vitrina-lock then starts
   hyprlock. niri keeps the session locked in between.

   VITRINA_LOCK_INSTANT=1   lock at once, no animation (before suspend)
   VITRINA_LOCK_GRACE=n     for n seconds any key or mouse movement unlocks */
ShellRoot {
    id: locker

    readonly property bool instant: Quickshell.env("VITRINA_LOCK_INSTANT") === "1"
    property real graceUntil: Date.now() + 1000 * Number(Quickshell.env("VITRINA_LOCK_GRACE") || 0)
    readonly property string flag: `${Quickshell.env("XDG_RUNTIME_DIR")}/vitrina-locked`
    readonly property string mainName: Quickshell.env("FROGIX_MAIN_SCREEN") || ""

    property string phase: "ready"   // ready, checking, wrong, done
    property string password: ""
    property bool failed: false      // until the next keystroke
    property bool shown: instant     // the clock and the field are in
    property bool overlay: false
    property real cover: 0           // how far the overlay covers the screen
    property real drift: 0           // the wallpaper's slow zoom, 0 to 1
    property bool begun: false
    property bool leaving: false
    property string wallpaper: ""
    property string time: ""
    property string date: ""

    function isMain(screen) {
        const names = Quickshell.screens.map(s => s.name)
        return screen !== null && screen.name === (names.includes(mainName) ? mainName : names[0])
    }

    function begin() {
        if (begun)
            return
        begun = true
        if (instant) {
            engage()
        } else {
            overlay = true
            coverIn.start()
            coverCap.start()
        }
    }

    function engage() {
        coverCap.stop()
        if (leaving || lock.locked)
            return
        cover = 1
        lock.locked = true
        secureCap.start()
    }

    function type(text) {
        if (phase !== "ready")
            return
        password = text
        if (text.length > 0)
            failed = false
    }

    function submit() {
        if (phase !== "ready" || password.length === 0 || !lock.secure)
            return
        failed = false
        phase = "checking"
        if (!pam.start())
            deny()
    }

    function deny() {
        phase = "wrong"
        forgive.restart()
    }

    function unlock() {
        if (leaving)
            return
        leaving = true
        coverIn.stop()
        phase = "done"
        if (lock.locked)
            celebrate.start()
        else
            Qt.quit() // nothing was locked yet
    }

    // input within the grace time counts as the password
    function stir() {
        if (Date.now() >= graceUntil)
            return false
        graceUntil = 0
        unlock()
        return true
    }

    // stops where it is while unlocking, so nothing jumps under the overlay
    SequentialAnimation {
        running: locker.shown && Motion.idle
        loops: Animation.Infinite
        NumberAnimation { target: locker; property: "drift"; to: 1; duration: 20000; easing.type: Easing.InOutSine }
        NumberAnimation { target: locker; property: "drift"; to: 0; duration: 20000; easing.type: Easing.InOutSine }
    }

    Component.onCompleted: Quickshell.watchFiles = false // a rebuild must not reload a lock

    IpcHandler {
        target: "lock"
        // the computer is going to sleep: no more free unlocking
        function seal(): void { locker.graceUntil = 0 }
    }

    FileView {
        path: `${Quickshell.env("HOME")}/.cache/wal/colors.json`
        blockLoading: true
        onLoaded: {
            try {
                locker.wallpaper = JSON.parse(this.text()).wallpaper ?? ""
            } catch (e) {
                // no wallpaper: the background colour alone
            }
        }
    }

    Timer {
        interval: 1000
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: {
            const now = new Date()
            locker.time = Qt.formatTime(now, "HH:mm")
            locker.date = now.toLocaleDateString(Qt.locale("en_US"), "dddd d MMMM")
        }
    }

    // reduced motion is a setting; ask for it, but never wait long to lock
    Process {
        command: ["frogix-settings", "dump"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const values = JSON.parse(this.text).values
                    Motion.calm = values["look.reduceMotion"].value === true
                    Motion.lively = values["look.idleMotion"].value !== false
                } catch (e) {
                    // full motion
                }
                locker.begin()
            }
        }
    }
    Timer { interval: locker.instant ? 1 : 250; running: true; onTriggered: locker.begin() }

    NumberAnimation {
        id: coverIn
        target: locker
        property: "cover"
        from: 0
        to: 1
        duration: Motion.calm ? Motion.fadeOver : 520
        easing.type: Easing.BezierSpline
        easing.bezierCurve: Motion.sweep
        onFinished: locker.engage()
    }
    // a screen that is off draws no frames
    Timer { id: coverCap; interval: 900; onTriggered: locker.engage() }
    Timer { id: secureCap; interval: 3000; onTriggered: if (!lock.secure) Qt.exit(1) }

    // one beat for the lock surfaces to draw, then the overlay under them goes
    Timer {
        id: settle
        interval: 60
        onTriggered: {
            locker.overlay = false
            locker.shown = true
        }
    }

    Timer { id: forgive; interval: 460; onTriggered: { locker.password = ""; locker.failed = true; locker.phase = "ready" } }

    // the tick has its moment, the overlay comes up underneath, then unlock
    Timer {
        id: celebrate
        interval: Motion.calm ? 120 : 620
        onTriggered: {
            locker.shown = false
            locker.cover = 1
            locker.overlay = true
            release.start()
        }
    }
    Timer {
        id: release
        interval: 90
        onTriggered: {
            lock.locked = false
            coverOut.start()
            quitCap.start()
        }
    }
    NumberAnimation {
        id: coverOut
        target: locker
        property: "cover"
        from: 1
        to: 0
        duration: Motion.calm ? Motion.fadeOver : 560
        easing.type: Easing.BezierSpline
        easing.bezierCurve: Motion.sweep
        onFinished: Qt.quit()
    }
    Timer { id: quitCap; interval: 1500; onTriggered: Qt.quit() }

    PamContext {
        id: pam
        config: "hyprlock" // the same service, so it unlocks the keyring too
        onPamMessage: if (responseRequired) respond(locker.password)
        onCompleted: result => {
            if (result === PamResult.Success)
                locker.unlock()
            else
                locker.deny()
        }
        onError: locker.deny()
    }

    WlSessionLock {
        id: lock

        onSecureChanged: {
            if (!secure)
                return
            secureCap.stop()
            Quickshell.execDetached(["touch", locker.flag])
            settle.start()
        }
        // the compositor took the lock away, or never gave it
        onLockedChanged: if (!locked && !locker.leaving) Qt.exit(1)

        WlSessionLockSurface {
            id: surface
            color: "black"

            LockFace {
                anchors.fill: parent
                ctl: locker
                main: locker.isMain(surface.screen)
            }

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.BlankCursor
                property var from: null
                onPositionChanged: mouse => {
                    if (from === null)
                        from = Qt.point(mouse.x, mouse.y)
                    else if (Math.hypot(mouse.x - from.x, mouse.y - from.y) > 12)
                        locker.stir()
                }
                onPressed: locker.stir()
            }

            // any screen may hold the keyboard. unseen; the dots stand for it
            TextInput {
                id: input
                opacity: 0
                focus: true
                echoMode: TextInput.Password
                inputMethodHints: Qt.ImhSensitiveData | Qt.ImhNoPredictiveText
                readOnly: locker.phase !== "ready"
                Component.onCompleted: forceActiveFocus()
                onTextEdited: locker.type(text)
                onAccepted: locker.submit()
                Keys.onPressed: event => {
                    if (locker.stir()) {
                        event.accepted = true
                    } else if (event.key === Qt.Key_Escape
                               || (event.key === Qt.Key_U && (event.modifiers & Qt.ControlModifier))) {
                        locker.type("")
                        event.accepted = true
                    }
                }

                Connections {
                    target: locker
                    function onPasswordChanged() {
                        if (input.text !== locker.password)
                            input.text = locker.password
                    }
                }
            }
        }
    }

    Variants {
        model: locker.overlay ? Quickshell.screens : []

        PanelWindow {
            id: over
            required property var modelData
            readonly property bool main: locker.isMain(modelData)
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
            WlrLayershell.namespace: "vitrina-lock"
            // on the way in, keys must stop reaching the windows below
            WlrLayershell.keyboardFocus: main && !locker.leaving ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
            mask: Region {}

            LockFace {
                id: copy
                anchors.fill: parent
                ctl: locker
                main: over.main
            }

            Iris {
                anchors.fill: parent
                picture: copy
                progress: locker.cover
                // out of the island on the way in, into the tick on the way out
                origin: locker.leaving ? Qt.point(width / 2, height / 2 + 70)
                                    : Qt.point(width / 2, over.main ? Colors.barHeight / 2 : 0)
            }
        }
    }
}
