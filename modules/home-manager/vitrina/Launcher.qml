import QtQuick
import Quickshell
import Quickshell.Widgets
import "."

/* The launcher stays ready while its overlay releases input. The shell owns
   the query and results so keyboard shortcuts and IPC share the same state. */
Item {
    id: root

    required property var host
    required property bool shown

    readonly property var modeInfo: host.launcherModeInfo

    function focusInput() {
        Qt.callLater(function () {
            input.forceActiveFocus()
        })
    }

    function syncInput() {
        if (input.text !== host.launcherQuery)
            input.text = host.launcherQuery
    }

    Shortcut {
        sequence: "Escape"
        enabled: root.host.launcherOpen
        onActivated: root.host.closeLauncher()
    }

    Shortcut {
        sequence: "Tab"
        enabled: root.host.launcherOpen
        onActivated: root.host.cycleLauncherMode(1)
    }

    Shortcut {
        sequence: "Shift+Tab"
        enabled: root.host.launcherOpen
        onActivated: root.host.cycleLauncherMode(-1)
    }

    Shortcut {
        sequence: "Down"
        enabled: root.host.launcherOpen
        onActivated: root.host.launcherMove(1)
    }

    Shortcut {
        sequence: "Up"
        enabled: root.host.launcherOpen
        onActivated: root.host.launcherMove(-1)
    }

    Component.onCompleted: {
        if (root.host.launcherOpen) {
            root.syncInput()
            root.focusInput()
            resultList.positionViewAtBeginning()
        }
    }

    Connections {
        target: root.host

        function onLauncherOpenChanged() {
            if (root.host.launcherOpen) {
                root.syncInput()
                root.focusInput()
                resultList.positionViewAtBeginning()
            }
        }

        function onLauncherModeChanged() {
            root.syncInput()
            if (root.host.launcherOpen)
                root.focusInput()
        }

        function onLauncherQueryChanged() {
            root.syncInput()
        }

        function onLauncherIndexChanged() {
            results.reveal(root.host.launcherIndex)
        }
    }

    Item {
        anchors.fill: parent
        anchors.margins: 20

        Rectangle {
            id: searchBox
            width: parent.width
            height: 60
            y: root.shown ? 0 : -16
            opacity: root.shown ? 1 : 0
            radius: 30
            color: Colors.card
            border.width: 1
            border.color: Colors.hairline

            Behavior on y {
                NumberAnimation { duration: Motion.launcherSearch; easing.type: Easing.OutCubic }
            }
            Behavior on opacity {
                NumberAnimation { duration: Motion.launcherSearch; easing.type: Easing.OutCubic }
            }

            Behavior on border.color {
                ColorAnimation { duration: Motion.quick }
            }

            Text {
                id: searchIcon
                x: 22
                anchors.verticalCenter: parent.verticalCenter
                text: root.modeInfo.icon
                font.family: "Maple Mono NF"
                font.pixelSize: 22
                color: Colors.accent
            }

            Text {
                anchors.left: input.left
                anchors.verticalCenter: input.verticalCenter
                visible: input.text.length === 0
                text: root.modeInfo.placeholder
                font.pixelSize: 22
                font.family: Look.boldFont
                font.weight: Font.Bold
                color: Colors.muted
            }

            TextInput {
                id: input
                anchors.left: searchIcon.right
                anchors.leftMargin: 16
                anchors.right: hint.left
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                height: parent.height
                verticalAlignment: TextInput.AlignVCenter
                font.pixelSize: 22
                font.family: Look.boldFont
                font.weight: Font.Bold
                color: Colors.fg
                selectionColor: Colors.accent
                selectedTextColor: Colors.accentText
                selectByMouse: true
                clip: true

                onTextChanged: root.host.setLauncherQuery(text)

                onAccepted: root.host.launcherActivate(root.host.launcherIndex)
            }

            Text {
                id: hint
                anchors.right: parent.right
                anchors.rightMargin: 24
                anchors.verticalCenter: parent.verticalCenter
                text: "↑↓  ↵  esc"
                font.pixelSize: 12
                color: Colors.muted
            }
        }

        // Clip the sliding rows below the search field so typing stays visible.
        Item {
            anchors.top: parent.top
            anchors.topMargin: searchBox.height + 12
            anchors.bottom: parent.bottom
            width: parent.width
            clip: true

            Column {
                width: parent.width
                height: parent.height
                spacing: 12
                y: root.shown ? 0 : -52
                opacity: root.shown ? 1 : 0

                Behavior on y {
                    id: slide
                    NumberAnimation { duration: slide.targetValue === 0 ? Motion.panel : Motion.launcherClose; easing.type: Easing.OutQuad }
                }
                Behavior on opacity {
                    id: fade
                    NumberAnimation { duration: fade.targetValue > 0 ? Motion.panel : Motion.launcherClose; easing.type: Easing.OutCubic }
                }

                Item {
                    id: tabRow
                    width: parent.width
                    height: 36

                    readonly property int at: root.host.launcherModes.findIndex(m => m.id === root.host.launcherMode)

                    Rectangle {
                        readonly property Item target: modeTabs.count > 0 ? modeTabs.itemAt(tabRow.at) : null
                        x: target ? target.x : 0
                        width: target ? target.width : 0
                        height: parent.height
                        radius: height / 2
                        color: Colors.accent
                        Behavior on x { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.swell } }
                        Behavior on width { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.swell } }
                    }

                    Row {
                        spacing: 4

                        Repeater {
                            id: modeTabs
                            model: root.host.launcherModes

                            delegate: Rectangle {
                                required property var modelData
                                width: tabLabel.implicitWidth + 32
                                height: 36
                                radius: 18
                                color: root.host.launcherMode !== modelData.id && tabHover.containsMouse ? Colors.card : "transparent"

                                Behavior on color {
                                    ColorAnimation { duration: Motion.quick }
                                }

                                Text {
                                    id: tabLabel
                                    anchors.centerIn: parent
                                    text: modelData.icon + "  " + modelData.label
                                    font.pixelSize: 12
                                    font.family: Look.boldFont
                                    font.weight: Font.Bold
                                    color: root.host.launcherMode === modelData.id ? Colors.accentText : (tabHover.containsMouse ? Colors.fg : Colors.muted)
                                }

                                MouseArea {
                                    id: tabHover
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        root.host.setLauncherMode(modelData.id)
                                        root.focusInput()
                                    }
                                }
                            }
                        }
                    }
                }

                Item {
                    id: results
                    width: parent.width
                    height: parent.height - tabRow.height - parent.spacing
                    readonly property bool scrollable: resultList.contentHeight > resultList.height
                    readonly property real maxScrollY: Math.max(0, resultList.contentHeight - resultList.height)
                    readonly property int rowStep: 60 // row height + list spacing

                    function scrollTo(y) {
                        scrollAnim.stop()
                        scrollAnim.to = Math.max(0, Math.min(maxScrollY, y))
                        scrollAnim.start()
                    }

                    function reveal(index) {
                        const top = index * rowStep
                        const at = scrollAnim.running ? scrollAnim.to : resultList.contentY
                        if (top < at)
                            scrollTo(top)
                        else if (top + rowStep > at + resultList.height)
                            scrollTo(top + rowStep - resultList.height)
                    }

                    NumberAnimation {
                        id: scrollAnim
                        target: resultList
                        property: "contentY"
                        duration: Motion.fade
                        easing.type: Easing.OutCubic
                    }

                    ListView {
                        id: resultList
                        anchors.fill: parent
                        anchors.rightMargin: preview.active ? preview.width + 12 : 0
                        clip: true
                        spacing: 3
                        boundsBehavior: Flickable.StopAtBounds
                        cacheBuffer: 0
                        reuseItems: true
                        model: root.host.launcherItems
                        currentIndex: root.host.launcherIndex

                        highlightFollowsCurrentItem: false

                        Rectangle {
                            parent: resultList.contentItem
                            z: -1
                            visible: root.host.launcherItems.length > 0
                            y: resultList.originY + Math.max(0, root.host.launcherIndex) * results.rowStep
                            width: resultList.width - (results.scrollable ? 12 : 0)
                            height: results.rowStep - resultList.spacing
                            radius: Colors.cardRadius
                            color: Colors.selected
                            Behavior on y { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.swell } }
                        }

                        WheelHandler {
                            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                            onWheel: (event) => {
                                if (!results.scrollable)
                                    return
                                if (event.pixelDelta.y !== 0) {
                                    scrollAnim.stop()
                                    resultList.contentY = Math.max(0, Math.min(results.maxScrollY, resultList.contentY - event.pixelDelta.y * 1.5))
                                } else {
                                    results.scrollTo((scrollAnim.running ? scrollAnim.to : resultList.contentY) - (event.angleDelta.y / 120) * 110)
                                }
                                event.accepted = true
                            }
                        }

                        delegate: Rectangle {
                            id: row
                            readonly property bool current: index === root.host.launcherIndex
                            required property var modelData
                            required property int index

                            width: resultList.width - (results.scrollable ? 10 : 0)
                            height: 57
                            radius: Colors.cardRadius
                            color: "transparent"

                            Row {
                                x: 14
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 28
                                spacing: 14

                                Item {
                                    width: 32
                                    height: 32
                                    anchors.verticalCenter: parent.verticalCenter

                                    IconImage {
                                        anchors.fill: parent
                                        visible: modelData.kind !== "emoji" && (modelData.icon || "").length > 0
                                        source: modelData.kind === "app" ? root.host.resolveAppIcon(modelData.icon) : modelData.icon || ""
                                        implicitSize: 32
                                    }

                                    Text {
                                        anchors.centerIn: parent
                                        visible: modelData.kind === "emoji"
                                        text: modelData.char || ""
                                        font.family: "Noto Color Emoji"
                                        font.pixelSize: 22
                                    }

                                    Text {
                                        anchors.centerIn: parent
                                        visible: modelData.kind !== "emoji" && (modelData.icon || "").length === 0
                                        text: root.modeInfo.icon
                                        font.family: "Maple Mono NF"
                                        font.pixelSize: 15
                                        color: row.current ? Colors.accentText : Colors.accent
                                    }
                                }

                                Column {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - 46
                                    spacing: 2

                                    Text {
                                        width: parent.width
                                        text: modelData.title
                                        textFormat: Text.PlainText
                                        font.pixelSize: 15
                                        font.family: Look.boldFont
                                        font.weight: Font.ExtraBold
                                        color: row.current ? Colors.accentText : Colors.fg
                                        Behavior on color { ColorAnimation { duration: Motion.quick } }
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        width: parent.width
                                        visible: text.length > 0
                                        text: modelData.subtitle
                                        font.pixelSize: 12
                                        color: row.current ? Colors.alpha(Colors.accentText, "c8") : Colors.muted
                                        Behavior on color { ColorAnimation { duration: Motion.quick } }
                                        elide: Text.ElideRight
                                    }
                                }
                            }

                            MouseArea {
                                id: rowHover
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onEntered: root.host.launcherIndex = index
                                onClicked: {
                                    root.host.launcherIndex = index
                                    root.host.launcherActivate(index)
                                }
                            }
                        }
                    }

                    Rectangle {
                        id: bottomFade
                        visible: results.scrollable && resultList.contentY < results.maxScrollY - 2
                        anchors.left: parent.left
                        anchors.right: resultList.right
                        anchors.bottom: parent.bottom
                        height: 28
                        z: 2
                        gradient: Gradient {
                            GradientStop { position: 0.0; color: "transparent" }
                            GradientStop { position: 1.0; color: Colors.bg }
                        }
                    }

                    Rectangle {
                        id: launcherScrollTrack
                        visible: results.scrollable
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        anchors.right: resultList.right
                        width: 4
                        radius: 2
                        color: Colors.card

                        readonly property real thumbH: Math.max(24, (resultList.height / Math.max(1, resultList.contentHeight)) * height)
                        readonly property real scrollRatio: results.maxScrollY > 0 ? Math.max(0, Math.min(1, resultList.contentY / results.maxScrollY)) : 0

                        Rectangle {
                            width: parent.width
                            height: launcherScrollTrack.thumbH
                            y: launcherScrollTrack.scrollRatio * (launcherScrollTrack.height - height)
                            radius: 2
                            color: Colors.alpha(Colors.fg, "3d")
                        }
                    }

                    // Keep the selected entry visible while the pointer moves
                    // from the row into the preview to scroll through it.
                    Loader {
                        id: preview
                        readonly property var entry: root.host.launcherItems[root.host.launcherIndex]
                        active: root.host.launcherMode === "clipboard" && entry?.kind === "clipboard"
                        anchors.right: parent.right
                        width: Math.round(parent.width * 0.52)
                        height: parent.height

                        sourceComponent: Rectangle {
                            color: Colors.card
                            radius: Colors.cardRadius

                            Image {
                                id: previewImage
                                anchors.fill: parent
                                anchors.margins: 14
                                source: preview.entry?.icon || ""
                                sourceSize: Qt.size(width, height)
                                fillMode: Image.PreserveAspectFit
                                asynchronous: true
                                visible: status === Image.Ready
                            }

                            Flickable {
                                id: previewText
                                anchors.fill: parent
                                anchors.margins: 16
                                visible: previewImage.status === Image.Null || previewImage.status === Image.Error
                                clip: true
                                boundsBehavior: Flickable.StopAtBounds
                                contentWidth: width
                                contentHeight: fullText.implicitHeight

                                WheelScroll { id: previewWheel; view: previewText }

                                Connections {
                                    target: preview
                                    function onEntryChanged() {
                                        previewWheel.glide.stop()
                                        previewText.contentY = 0
                                    }
                                }

                                Text {
                                    id: fullText
                                    width: previewText.width
                                    text: preview.entry?.copyText || ""
                                    textFormat: Text.PlainText
                                    wrapMode: Text.Wrap
                                    font.pixelSize: 15
                                    color: Colors.fg
                                }
                            }

                            Rectangle {
                                visible: previewText.visible && previewText.contentHeight > previewText.height
                                width: 4
                                radius: 2
                                color: Colors.alpha(Colors.fg, "3d")
                                anchors.right: parent.right
                                anchors.rightMargin: 6
                                height: Math.max(20, previewText.height * previewText.visibleArea.heightRatio)
                                y: previewText.y + (previewText.height - height) * previewText.contentY
                                    / Math.max(1, previewText.contentHeight - previewText.height)
                            }
                        }
                    }

                    Column {
                        anchors.centerIn: parent
                        width: parent.width - 40
                        spacing: 8
                        visible: root.host.launcherItems.length === 0

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: root.modeInfo.icon
                            font.family: "Maple Mono NF"
                            font.pixelSize: 32
                            color: Colors.alpha(Colors.accent, "aa")
                        }

                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            text: root.host.launcherHint
                            font.pixelSize: 14
                            color: Colors.muted
                            wrapMode: Text.Wrap
                        }
                    }
                }
            }
        }
    }
}
