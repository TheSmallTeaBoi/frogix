import QtQuick

/* The login screen, laid out like the lock screen (hyprlock.conf in
   home-manager/pywal.nix) so the two feel like one. Colours and picture come
   from theme.conf, and from the last theme the user had through
   theme.conf.user, which rice-apply writes. */
Rectangle {
    id: root

    readonly property color background: config.Background
    readonly property color foreground: config.Foreground
    readonly property color accent: config.Accent
    readonly property color accentText: config.AccentText
    readonly property color field: config.Field
    readonly property color error: config.Error
    readonly property string font: config.Font
    property int user: userModel.lastIndex >= 0 ? userModel.lastIndex : 0
    property string userName: userModel.lastUser
    property int session: sessionModel.lastIndex >= 0 ? sessionModel.lastIndex : 0
    property string sessionName: ""
    property bool checking: false
    property bool failed: false

    width: 1920
    height: 1080
    color: background         // what the boot animation ends on

    function login() {
        if (checking || password.text.length === 0)
            return
        checking = true
        failed = false
        sddm.login(userName, password.text, session)
    }

    Connections {
        target: sddm
        function onLoginFailed() {
            root.checking = false
            root.failed = true
            password.text = ""
            shake.restart()
        }
        function onLoginSucceeded() {
            leave.start()
        }
    }

    // Show on every view: under Wayland/Weston kiosk-shell, primaryScreen is
    // whichever connector DRM enumerates first (often a side monitor), and
    // kiosk-shell stacks all greeter views on one output — so hiding stage on
    // non-primary views makes the second view a blank rectangle covering the
    // login screen.
    Item {
        id: stage
        anchors.fill: parent
        opacity: 0
        Component.onCompleted: arrive.start()

        NumberAnimation { id: arrive; target: stage; property: "opacity"; to: 1; duration: 600; easing.type: Easing.OutCubic }
        NumberAnimation { id: leave; target: stage; property: "opacity"; to: 0; duration: 300 }

        Image {
            anchors.fill: parent
            source: "file://" + config.Picture
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            opacity: status === Image.Ready ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 500 } }
        }

        Rectangle {
            anchors.fill: parent
            color: Qt.alpha(root.background, 0.55)
        }

        Timer {
            interval: 1000
            repeat: true
            running: true
            triggeredOnStart: true
            onTriggered: {
                const now = new Date()
                clock.text = Qt.formatTime(now, "HH:mm")
                day.text = now.toLocaleDateString(Qt.locale("en_US"), "dddd d MMMM")
            }
        }

        Text {
            id: clock
            anchors.horizontalCenter: parent.horizontalCenter
            y: parent.height / 2 - 150 - height / 2
            font.family: config.BoldFont
            font.weight: Font.Black
            font.pixelSize: 172
            color: root.foreground
        }

        Text {
            id: day
            anchors.horizontalCenter: parent.horizontalCenter
            y: parent.height / 2 - 40 - height / 2
            font.family: root.font
            font.pixelSize: 29
            color: root.foreground
        }

        Row {
            id: people
            anchors.horizontalCenter: parent.horizontalCenter
            y: parent.height / 2 + 14
            spacing: 8

            Repeater {
                model: userModel

                Rectangle {
                    id: person
                    required property int index
                    required property string name
                    required property string realName
                    readonly property bool on: index === root.user
                    readonly property bool alone: people.children.length <= 2
                    width: personName.implicitWidth + 28
                    height: 34
                    radius: 17
                    color: alone ? "transparent" : (on ? root.accent : Qt.alpha(root.field, 0.8))
                    Component.onCompleted: if (on) root.userName = name
                    Behavior on color { ColorAnimation { duration: 140 } }

                    Text {
                        id: personName
                        anchors.centerIn: parent
                        text: person.realName.length > 0 ? person.realName : person.name
                        font.family: config.BoldFont
                        font.pixelSize: 16
                        font.weight: Font.Bold
                        color: person.on && !person.alone ? root.accentText : root.foreground
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.user = person.index
                            root.userName = person.name
                            password.forceActiveFocus()
                        }
                    }
                }
            }
        }

        Rectangle {
            id: box
            property real nudge: 0
            x: (parent.width - width) / 2 + nudge
            y: parent.height / 2 + 62
            width: 320
            height: 58
            radius: 29
            color: root.field
            border.width: 3
            border.color: root.failed ? root.error : (root.checking ? root.accent : root.field)
            Behavior on border.color { ColorAnimation { duration: 180 } }

            SequentialAnimation {
                id: shake
                NumberAnimation { target: box; property: "nudge"; to: -10; duration: 45 }
                NumberAnimation { target: box; property: "nudge"; to: 10; duration: 70 }
                NumberAnimation { target: box; property: "nudge"; to: -5; duration: 60 }
                NumberAnimation { target: box; property: "nudge"; to: 0; duration: 60 }
            }

            TextInput {
                id: password
                anchors.fill: parent
                anchors.leftMargin: 26
                anchors.rightMargin: 26
                horizontalAlignment: TextInput.AlignHCenter
                verticalAlignment: TextInput.AlignVCenter
                clip: true
                focus: true
                echoMode: TextInput.Password
                passwordCharacter: "\u25cf"
                font.family: root.font
                font.pixelSize: 17
                color: root.foreground
                cursorVisible: false
                cursorDelegate: Item {}
                onTextEdited: root.failed = false
                onAccepted: root.login()
                Component.onCompleted: forceActiveFocus()

                Text {
                    anchors.centerIn: parent
                    visible: password.text.length === 0
                    text: root.failed ? "Wrong password" : "Password"
                    font.family: root.font
                    font.pixelSize: 17
                    color: root.failed ? root.error : Qt.alpha(root.foreground, 0.6)
                }
            }
        }

        component Quiet: Text {
            id: quiet
            signal clicked()
            font.family: config.BoldFont
            font.pixelSize: 16
            font.weight: Font.Bold
            color: Qt.alpha(root.foreground, spot.containsMouse ? 1 : 0.7)
            Behavior on color { ColorAnimation { duration: 140 } }

            MouseArea {
                id: spot
                anchors.fill: parent
                anchors.margins: -10
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: quiet.clicked()
            }
        }

        // which desktop to start; only a question when there are several
        Quiet {
            x: 32
            y: parent.height - height - 28
            visible: sessionModel.rowCount() > 1
            text: root.sessionName
            onClicked: root.session = (root.session + 1) % sessionModel.rowCount()
        }

        Repeater {
            model: sessionModel

            Item {
                required property int index
                required property string name
                readonly property bool on: index === root.session
                onOnChanged: if (on) root.sessionName = name
                Component.onCompleted: if (on) root.sessionName = name
            }
        }

        Row {
            anchors.right: parent.right
            anchors.rightMargin: 32
            y: parent.height - height - 28
            spacing: 28

            Quiet { visible: sddm.canSuspend; text: "Sleep"; onClicked: sddm.suspend() }
            Quiet { visible: sddm.canReboot; text: "Restart"; onClicked: sddm.reboot() }
            Quiet { visible: sddm.canPowerOff; text: "Shut down"; onClicked: sddm.powerOff() }
        }
    }
}
