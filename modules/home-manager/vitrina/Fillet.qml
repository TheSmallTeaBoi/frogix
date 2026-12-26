import QtQuick
import QtQuick.Shapes
import "."

/* The curved join between a panel and the edge it comes out of. Fills one
   corner of its square and leaves a quarter circle open. */
Item {
    id: root

    property real size: 0
    property bool atLeft: false      // which corner is filled
    property bool atBottom: false

    width: size
    height: size
    visible: size > 0.5

    Shape {
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        transform: Scale {
            origin.x: root.size / 2
            origin.y: root.size / 2
            xScale: root.atLeft ? -1 : 1
            yScale: root.atBottom ? -1 : 1
        }

        ShapePath {
            strokeWidth: -1
            fillColor: Colors.bg
            startX: 0
            startY: 0
            PathLine { x: root.size; y: 0 }
            PathLine { x: root.size; y: root.size }
            PathArc {
                x: 0
                y: 0
                radiusX: root.size
                radiusY: root.size
                direction: PathArc.Counterclockwise
            }
        }
    }
}
