import QtQuick
import "Lyrics.js" as Lyrics
import "."

/* Scrolling lyrics for the island's Media tab. Timed lyrics follow the song
   and keep the current line centred; scrolling by hand works until the next
   line takes over. Untimed ones are plain text to scroll through. Where the
   entry carries word timing, the current line lights up word by word as the
   playhead passes each word. */
Item {
    id: root

    property var lines: []
    property bool synced: false
    property int currentLine: -1
    /* playhead position in seconds, updated by the shell's lyric tick */
    property real lyricPos: 0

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

        delegate: Item {
            id: row
            required property var modelData
            required property int index
            /* not isCurrentItem: a ListView selects row 0 by itself */
            readonly property bool current: root.synced && index === root.currentLine
            /* -1 when this line has no word timing, so it lights as a whole.
               wordIndexAt is guarded so an untimed or malformed line never
               throws here and takes the delegate down. */
            readonly property int litWord: current ? Lyrics.wordIndexAt(modelData, root.lyricPos) : -1

            width: ListView.view.width
            height: wordFlow.visible ? wordFlow.height : plainLine.height

            /* word-by-word rendering, only for the current line when its
               entry carries word tags */
            Flow {
                id: wordFlow
                visible: row.litWord >= 0
                anchors.left: parent.left
                anchors.right: parent.right
                /* gaps come from the words: syllables of one word touch */
                spacing: 0

                Repeater {
                    model: wordFlow.visible ? Lyrics.wordGroups(row.modelData.words) : []

                    /* one word, in as many syllables as it is timed in */
                    delegate: Row {
                        id: group
                        required property var modelData

                        Repeater {
                            model: group.modelData

                            delegate: Text {
                                required property var modelData
                                readonly property bool lit: modelData.index <= row.litWord

                                text: modelData.text
                                rightPadding: modelData.space ? 5 : 0
                                textFormat: Text.PlainText
                                wrapMode: Text.NoWrap
                                color: lit ? Colors.accent : Colors.fg
                                font.pixelSize: 14
                                font.family: Look.boldFont
                                font.weight: Font.Bold

                                Behavior on color {
                                    ColorAnimation { duration: Motion.quick }
                                }
                            }
                        }
                    }
                }
            }

            /* the original whole-line rendering: untimed lyrics, lines
               without word tags, and every non-current line */
            Text {
                id: plainLine
                visible: !wordFlow.visible
                width: parent.width
                text: row.modelData.text.length > 0 ? row.modelData.text : "\u00b7 \u00b7 \u00b7"
                wrapMode: Text.Wrap
                /* lyrics come from the network: never let them be markup */
                textFormat: Text.PlainText
                color: row.current ? Colors.accent : Colors.fg
                opacity: row.current || !root.synced ? 1 : 0.5
                font.pixelSize: 14
                font.family: row.current ? Look.boldFont : Qt.application.font.family
                font.weight: row.current ? Font.Bold : Font.Normal

                Behavior on opacity {
                    NumberAnimation { duration: Motion.fade }
                }
            }
        }
    }
}
