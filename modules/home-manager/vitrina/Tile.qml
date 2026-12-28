import QtQuick
import "."

/* A control in the island. Wide tiles show an icon, a title and a state;
   compact ones an icon over one word. On is solid accent; the shape stays the
   same, so the grid stays even. A tile that both toggles and has a view gets a
   chevron for the view, which right click also opens. */
Rectangle {
    id: root

    property string icon: ""
    property string title: ""
    property string subtitle: ""   // wide tiles
    property string status: ""     // replaces the title of a compact tile while set
    property bool compact: false
    property bool active: false
    property bool alert: false     // being active needs attention, e.g. recording
    property bool toggles: false
    property bool hasView: true
    property int order: 0          // place in the arrival sequence
    default property alias extra: extraRow.data

    signal toggled()
    signal opened()

    readonly property color tone: alert ? Colors.danger : Colors.accent
    readonly property color ink: active ? (alert ? Colors.dangerText : Colors.accentText) : Colors.fg

    height: compact ? 76 : 64
    radius: Math.min(Colors.cardRadius, height / 2)
    color: active ? (hover.containsMouse ? Qt.lighter(tone, 1.08) : tone) : (hover.containsMouse ? Colors.cardHover : Colors.card)

    property real reveal: 1
    opacity: reveal
    scale: (hover.pressed ? 0.94 : 1) * (0.9 + 0.1 * reveal)
    transform: Translate { y: (1 - root.reveal) * 26 }

    Behavior on color { ColorAnimation { duration: Motion.quick } }
    Behavior on scale {
        enabled: !entrance.running
        NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop }
    }

    onVisibleChanged: if (visible) entrance.restart()

    SequentialAnimation {
        id: entrance
        PropertyAction { target: root; property: "reveal"; value: 0 }
        PauseAnimation { duration: 40 + Motion.stagger * root.order }
        NumberAnimation { target: root; property: "reveal"; to: 1; duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.swell }
    }

    MouseArea {
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: (ev) => {
            if (root.toggles && ev.button === Qt.LeftButton)
                root.toggled()
            else if (root.hasView)
                root.opened()
        }
    }

    Text {
        id: glyph
        x: root.compact ? (root.width - width) / 2 : 20
        y: root.compact ? 15 : (root.height - height) / 2
        text: root.icon
        font.family: "Maple Mono NF"
        font.pixelSize: 22
        color: root.ink

        Behavior on color { ColorAnimation { duration: Motion.quick } }

        SequentialAnimation {
            id: glyphPop
            NumberAnimation { target: glyph; property: "scale"; to: 0.7; duration: 70 }
            NumberAnimation { target: glyph; property: "scale"; to: 1; duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop }
        }
    }

    onActiveChanged: glyphPop.restart()

    Text {
        visible: root.compact
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 11
        text: root.status.length > 0 ? root.status : root.title
        font.pixelSize: 12
        font.family: Look.boldFont
        font.weight: Font.Bold
        color: root.active ? root.ink : Colors.muted
    }

    Column {
        visible: !root.compact
        anchors.left: parent.left
        anchors.leftMargin: 58
        anchors.right: extraRow.left
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        spacing: 0

        Text {
            width: parent.width
            elide: Text.ElideRight
            text: root.title
            font.pixelSize: 15
            font.family: Look.boldFont
            font.weight: Font.ExtraBold
            color: root.ink
        }

        Text {
            width: parent.width
            elide: Text.ElideRight
            text: root.subtitle
            font.pixelSize: 12
            font.weight: Font.DemiBold
            color: root.active ? Colors.alpha(root.ink, "c8") : Colors.muted
        }
    }

    Row {
        id: extraRow
        anchors.right: chevron.visible ? chevron.left : parent.right
        anchors.rightMargin: chevron.visible ? 0 : 18
        anchors.verticalCenter: parent.verticalCenter
        spacing: 6
    }

    Item {
        id: chevron
        visible: root.toggles && root.hasView
        anchors.right: parent.right
        anchors.top: parent.top
        width: root.compact ? 26 : 38
        height: root.compact ? 26 : parent.height

        Text {
            anchors.centerIn: parent
            text: "\uf054"
            font.family: "Maple Mono NF"
            font.pixelSize: root.compact ? 9 : 12
            color: root.ink
            opacity: chevronHover.containsMouse ? 1 : 0.55
            scale: chevronHover.containsMouse ? 1.25 : 1
            Behavior on scale { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop } }
        }

        MouseArea {
            id: chevronHover
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.opened()
        }
    }
}
