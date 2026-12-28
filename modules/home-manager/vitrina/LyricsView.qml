import QtQuick
import "."

/* Scrolling lyrics for the island's Media tab. Timed lyrics follow the song
   and keep the current line centred; scrolling by hand works until the next
   line takes over. Untimed ones are plain text to scroll through. */
Item {
    id: root

    property var lines: []
    property bool synced: false
    property int currentLine: -1

    implicitHeight: 154

    Text {
        id: heading
        text: "LYRICS"
        color: Colors.muted
        font.pixelSize: 12
        font.family: Look.boldFont
        font.weight: Font.Bold
        font.letterSpacing: 1.2
    }

    Text {
        anchors.right: parent.right
        anchors.baseline: heading.baseline
        visible: !root.synced
        text: "no timing for this version"
        color: Colors.muted
        font.pixelSize: 12
    }

    ListView {
        id: list
        anchors.top: heading.bottom
        anchors.topMargin: 6
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        clip: true
        spacing: 6
        boundsBehavior: Flickable.StopAtBounds
        model: root.lines
        currentIndex: root.synced ? root.currentLine : -1
        highlightFollowsCurrentItem: true
        highlightRangeMode: root.synced ? ListView.ApplyRange : ListView.NoHighlightRange
        preferredHighlightBegin: height / 2 - 7
        preferredHighlightEnd: height / 2 + 7
        highlightMoveDuration: 260
        highlightMoveVelocity: -1

        delegate: Text {
            required property var modelData
            required property int index
            /* not isCurrentItem: a ListView selects row 0 by itself */
            readonly property bool current: root.synced && index === root.currentLine

            width: ListView.view.width
            text: modelData.text.length > 0 ? modelData.text : "\u00b7 \u00b7 \u00b7"
            wrapMode: Text.Wrap
            /* lyrics come from the network: never let them be markup */
            textFormat: Text.PlainText
            color: current ? Colors.accent : Colors.fg
            opacity: current || !root.synced ? 1 : 0.5
            font.pixelSize: 14
            font.family: current ? Look.boldFont : Qt.application.font.family
            font.weight: current ? Font.Bold : Font.Normal

            Behavior on opacity {
                NumberAnimation { duration: Motion.fade }
            }
        }
    }
}
