pragma Singleton

import QtQuick
import Quickshell

/* One set of timings and curves for the whole shell, so everything moves the
   same way. Curves are cubic beziers for Easing.BezierSpline. */
Singleton {
    id: motion

    /* small motion while nothing is happening, from frogix.look.idleMotion */
    property bool lively: true
    readonly property bool idle: lively && !calm
    /* everything that stirs on its own does it on this one beat, in short
       bursts: the screen reads as one thing, and rests in between */
    signal beat()
    Timer {
        interval: 12000
        repeat: true
        running: motion.idle
        onTriggered: motion.beat()
    }

    /* set by shell.qml from frogix.look.reduceMotion: things still fade, but
       nothing travels */
    property bool calm: false

    readonly property int quick: 140   // hover, colour, press
    readonly property int fade: 180    // opacity
    readonly property int move: calm ? 1 : 340    // rows, pills, sliders, view changes
    readonly property int panel: calm ? 1 : 480   // the island and launcher opening
    readonly property int launcherSearch: calm ? 1 : 160
    readonly property int launcherClose: calm ? 1 : 200
    readonly property int palette: 600 // a new wallpaper's colours
    readonly property int stagger: calm ? 0 : 26  // between neighbours arriving together

    readonly property int wave: 620    // a new theme crossing all screens
    readonly property int fadeOver: 420 // the same, with reduced motion

    // gathers speed and settles, for the wave
    readonly property list<real> sweep: [0.45, 0, 0.3, 1, 1, 1]
    // fast start, long soft landing
    readonly property list<real> glide: [0.2, 0, 0, 1, 1, 1]
    // overshoots a little, for panels and tiles arriving
    readonly property list<real> swell: [0.3, 1.3, 0.4, 1, 1, 1]
    // a clear bounce, only for small things
    readonly property list<real> pop: [0.34, 1.8, 0.5, 1, 1, 1]
}
