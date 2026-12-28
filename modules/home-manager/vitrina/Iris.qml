import QtQuick
import "."

/* Shows `picture` through a circle around `origin`: progress 0 is nothing and 1
   the whole of it. With `hole` the circle is cut out instead, so progress 0 is
   the whole picture and 1 nothing. With reduced motion it fades. */
ShaderEffect {
    id: root

    required property Item picture
    property real progress: 0
    property real hole: 0 // a number: the shader reads it as one
    property point origin: Qt.point(width / 2, 0)

    property var source: ShaderEffectSource {
        sourceItem: root.picture
        hideSource: true
    }
    readonly property real reach: Math.hypot(Math.max(origin.x, width - origin.x),
                                             Math.max(origin.y, height - origin.y))
    property size size: Qt.size(width, height)
    property real ring: Motion.calm ? 0 : 36
    // from nothing (rings and all) to past the farthest corner
    property real radius: Motion.calm ? (hole ? -1 : reach + 1)
                                      : (hole ? -ring + (reach + ring) * progress : (reach + ring) * progress)
    property color first: Colors.accent
    property color second: Colors.second
    property color third: Colors.third

    opacity: Motion.calm ? (hole ? 1 - progress : progress) : 1
    fragmentShader: "shaders/iris.frag.qsb"
}
