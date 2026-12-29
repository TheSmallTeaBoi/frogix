import QtQuick
import Quickshell
import "."

/* Settings, as a window of its own. The menu in the bar holds the switches you
   flip in passing; anything you would sit down for is here. */
FloatingWindow {
    id: root

    required property var host

    readonly property var pages: [
        { key: "network", icon: "\uf1eb", title: "Network", body: network },
        { key: "bluetooth", icon: "\uf293", title: "Bluetooth", body: bluetooth },
        { key: "appearance", icon: "\ue22b", title: "Appearance", body: appearance },
        { key: "displays", icon: "\uf108", title: "Displays", body: displays },
        { key: "input", icon: "\uf245", title: "Mouse and keyboard", body: input },
        { key: "sound", icon: "\uf028", title: "Sound", body: sound },
        { key: "notifications", icon: "\uf0f3", title: "Notifications", body: notifications },
        { key: "apps", icon: "\uf009", title: "Apps", body: apps },
        { key: "power", icon: "\uf011", title: "Power", body: power },
        { key: "shortcuts", icon: "\uf11c", title: "Shortcuts", body: shortcuts },
        { key: "computer", icon: "\uf109", title: "This computer", body: computer },
        { key: "configuration", icon: "\uf013", title: "Configuration", body: configuration },
        { key: "updates", icon: "\uf019", title: "Updates", body: updates }
    ].filter(p => p.key !== "updates" || host.hasUpdates)
    readonly property int at: Math.max(0, pages.findIndex(p => p.key === host.settingsPage))
    readonly property int rowHeight: 38

    title: "Settings"
    color: Colors.bg
    implicitWidth: 880
    implicitHeight: 640
    minimumSize: Qt.size(720, 480)

    onClosed: host.settingsOpen = false
    Component.onCompleted: host.settingsWindow = root
    Component.onDestruction: host.settingsWindow = null

    Component { id: network; PageNetwork { host: root.host } }
    Component { id: bluetooth; PageBluetooth { host: root.host } }
    Component { id: appearance; PageAppearance { host: root.host; room: view.height - 22 } }
    Component { id: displays; PageDisplays { host: root.host } }
    Component { id: input; PageInput { host: root.host } }
    Component { id: apps; PageApps { host: root.host } }
    Component { id: power; PagePower { host: root.host } }
    Component { id: configuration; PageConfiguration { host: root.host } }
    Component { id: updates; PageUpdates { host: root.host } }
    Component { id: sound; PageSound { host: root.host } }
    Component { id: notifications; PageNotifications { host: root.host } }
    Component { id: shortcuts; PageShortcuts { host: root.host } }
    Component {
        id: computer

        ThisComputer {
            cpu: root.host.sysCpu
            ram: root.host.sysRam
            temp: root.host.sysTemp
            about: root.host.about
            onDetails: root.host.openTaskManager()
        }
    }

    FocusScope {
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: root.host.settingsOpen = false
        Keys.onUpPressed: root.host.settingsPage = root.pages[Math.max(0, root.at - 1)].key
        Keys.onDownPressed: root.host.settingsPage = root.pages[Math.min(root.pages.length - 1, root.at + 1)].key

        Item {
            id: side
            x: 16
            y: 20
            width: 196

            Text {
                x: 12
                text: "Settings"
                font.pixelSize: 24
                font.family: Look.boldFont
                font.weight: Font.Black
                color: Colors.fg
            }

            Rectangle {
                y: 48 + root.at * (root.rowHeight + 2)
                width: parent.width
                height: root.rowHeight
                radius: Colors.controlRadius
                color: Colors.selected
                Glint {}
                Behavior on y { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.swell } }
            }

            Column {
                y: 48
                width: parent.width
                spacing: 2

                Repeater {
                    model: root.pages

                    Rectangle {
                        id: entry
                        required property var modelData
                        required property int index
                        readonly property bool on: index === root.at
                        width: parent.width
                        height: root.rowHeight
                        radius: Colors.controlRadius
                        color: !on && entryHover.containsMouse ? Colors.card : "transparent"
                        Behavior on color { ColorAnimation { duration: Motion.quick } }

                        Text {
                            x: 12
                            width: 24
                            anchors.verticalCenter: parent.verticalCenter
                            text: entry.modelData.icon
                            font.family: "Maple Mono NF"
                            font.pixelSize: 15
                            color: entry.on ? Colors.selectedText : Colors.muted
                            Behavior on color { ColorAnimation { duration: Motion.quick } }
                        }

                        Text {
                            x: 42
                            anchors.verticalCenter: parent.verticalCenter
                            text: entry.modelData.title
                            font.pixelSize: 14
                            font.family: entry.on ? Look.boldFont : Qt.application.font.family
                            font.weight: entry.on ? Font.Bold : Font.Normal
                            color: entry.on ? Colors.selectedText : Colors.fg
                            Behavior on color { ColorAnimation { duration: Motion.quick } }
                        }

                        MouseArea {
                            id: entryHover
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.host.settingsPage = entry.modelData.key
                        }
                    }
                }
            }
        }

        Text {
            id: heading
            x: side.x + side.width + 28
            y: 20
            text: root.pages[root.at].title
            font.pixelSize: 24
            font.family: Look.boldFont
            font.weight: Font.Black
            color: Colors.fg
        }

        Flickable {
            id: view
            WheelScroll { view: view }
            x: heading.x
            y: 68
            width: parent.width - x - 20
            height: parent.height - y
            contentHeight: page.height + 20
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentHeight > height

            Loader {
                id: page
                width: view.width - 6
                sourceComponent: root.pages[root.at].body
                onLoaded: {
                    view.contentY = 0
                    arrive.restart()
                }

                transform: Translate { id: shift }

                ParallelAnimation {
                    id: arrive
                    NumberAnimation { target: page; property: "opacity"; from: 0; to: 1; duration: Motion.fade }
                    NumberAnimation { target: shift; property: "y"; from: 22; to: 0; duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.glide }
                }
            }
        }

        Rectangle {
            visible: view.contentHeight > view.height
            x: parent.width - 10
            y: view.y + view.contentY / Math.max(1, view.contentHeight) * view.height
            width: 4
            height: Math.max(30, view.height / Math.max(1, view.contentHeight) * view.height - 8)
            radius: 2
            color: Colors.border
        }
    }
}
