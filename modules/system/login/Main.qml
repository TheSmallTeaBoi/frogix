import QtQuick

/* The login screen, laid out and moving like the lock screen
   (home-manager/vitrina/LockFace.qml) so the two feel like one. It ends on a
   plain colour with three bouncing balls, where the session's opening
   (vitrina/Intro.qml) takes over. Colours and picture come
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
    readonly property var dotColors: [accent, config.Second, config.Third]
    readonly property bool calm: config.Calm === "true"
    readonly property bool idle: config.Idle === "true"
    signal beat()
    property real drift: 0
    readonly property string font: config.Font
    property int user: userModel.lastIndex >= 0 ? userModel.lastIndex : 0
    property string userName: userModel.lastUser
    property int session: sessionModel.lastIndex >= 0 ? sessionModel.lastIndex : 0
    property string sessionName: ""
    property bool checking: false
    property bool failed: false
    property bool wrong: false       // the dots are still falling
    property bool done: false
    property bool here: false        // everything has been asked to arrive
    property string time: ""
    property real sunk: here && !done ? 0 : 80
    Behavior on sunk { NumberAnimation { duration: root.calm ? 1 : 620; easing.type: Easing.OutBack } }

    width: 1920
    height: 1080
    color: background         // what the boot animation ends on

    function login() {
        if (checking || done || wrong || password.text.length === 0)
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
            root.wrong = true
            forgive.restart()
            if (!root.calm)
                shake.restart()
        }
        function onLoginSucceeded() {
            root.checking = false
            root.done = true
            goodbye.start()
        }
    }

    Timer { id: forgive; interval: 460; onTriggered: { password.text = ""; root.wrong = false } }

    // the lock screen's slow zoom and beat
    Timer { interval: 12000; repeat: true; running: root.idle && !root.done; onTriggered: root.beat() }
    SequentialAnimation {
        running: root.idle && root.here && !root.done
        loops: Animation.Infinite
        NumberAnimation { target: root; property: "drift"; to: 1; duration: 20000; easing.type: Easing.InOutSine }
        NumberAnimation { target: root; property: "drift"; to: 0; duration: 20000; easing.type: Easing.InOutSine }
    }

    // the same bounces as vitrina/Motion.qml
    readonly property list<real> swell: [0.3, 1.3, 0.4, 1, 1, 1]
    readonly property list<real> pop: [0.34, 1.8, 0.5, 1, 1, 1]

    component Arrive: Item {
        id: arriving
        property int delay: 0
        property real travel: -60
        property list<real> curve: root.swell
        property bool here: root.here && !root.done
        property real p: here ? 1 : 0
        default property alias content: body.data

        implicitWidth: body.childrenRect.width
        implicitHeight: body.childrenRect.height

        Behavior on p {
            SequentialAnimation {
                PauseAnimation { duration: root.calm ? 0 : arriving.delay }
                NumberAnimation {
                    duration: root.calm ? 180 : 480
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: arriving.curve
                }
            }
        }

        Item {
            id: body
            anchors.fill: parent
            opacity: Math.max(0, Math.min(1, arriving.p))
            scale: root.calm ? 1 : 0.4 + 0.6 * arriving.p
            transform: Translate { y: root.calm ? 0 : (1 - arriving.p) * arriving.travel }
        }
    }

    component Ball: Rectangle {
        property int place: 0
        width: 13
        height: 13
        radius: width / 2
        color: root.dotColors[Math.max(0, place) % 3]
    }

    // Show on every view: under Wayland/Weston kiosk-shell, primaryScreen is
    // whichever connector DRM enumerates first (often a side monitor), and
    // kiosk-shell stacks all greeter views on one output — so hiding stage on
    // non-primary views makes the second view a blank rectangle covering the
    // login screen.
    Item {
        id: stage
        anchors.fill: parent
        Component.onCompleted: Qt.callLater(() => root.here = true)

        Image {
            anchors.fill: parent
            source: "file://" + config.Picture
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            scale: 1 + 0.07 * root.drift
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
                root.time = Qt.formatTime(now, "HH:mm")
                day.text = now.toLocaleDateString(Qt.locale("en_US"), "dddd d MMMM")
            }
        }

        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            y: parent.height / 2 - 150 - height / 2

            Repeater {
                model: 5

                Arrive {
                    id: digit
                    required property int index
                    readonly property string value: root.time.charAt(index)
                    delay: index * 55
                    travel: -120
                    onValueChanged: if (root.here) hop.restart()

                    Text {
                        id: glyph
                        text: digit.value
                        font.family: config.BoldFont
                        font.weight: Font.Black
                        font.pixelSize: 172
                        color: digit.index === 2 ? root.accent : root.foreground
                    }

                    SequentialAnimation {
                        id: sway
                        PauseAnimation { duration: digit.index * 110 }
                        NumberAnimation { target: glyph; property: "y"; to: -10; duration: 450; easing.type: Easing.InOutSine }
                        NumberAnimation { target: glyph; property: "y"; to: 0; duration: 650; easing.type: Easing.InOutSine }
                    }

                    Connections {
                        target: root
                        function onBeat() { if (!hop.running) sway.restart() }
                    }

                    SequentialAnimation {
                        id: hop
                        NumberAnimation { target: glyph; property: "y"; to: root.calm ? 0 : -24; duration: 140; easing.type: Easing.OutQuad }
                        NumberAnimation { target: glyph; property: "y"; to: 0; duration: 420; easing.type: Easing.OutBounce }
                    }
                }
            }
        }

        Arrive {
            anchors.horizontalCenter: parent.horizontalCenter
            y: parent.height / 2 - 40 - height / 2
            delay: 230
            curve: root.pop

            Rectangle {
                width: day.implicitWidth + 36
                height: 42
                radius: 21
                color: Qt.alpha(root.field, 0.85)

                Text {
                    id: day
                    anchors.centerIn: parent
                    font.family: root.font
                    font.pixelSize: 21
                    color: root.foreground
                }
            }
        }

        Row {
            id: people
            anchors.horizontalCenter: parent.horizontalCenter
            y: parent.height / 2 + 14
            spacing: 8
            opacity: root.done ? 0 : 1
            scale: root.here ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 180 } }
            Behavior on scale { NumberAnimation { duration: root.calm ? 1 : 620; easing.type: Easing.OutBack } }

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

        Arrive {
            x: (parent.width - 320) / 2
            y: parent.height / 2 + 62
            width: 320
            height: 58
            here: root.here
            delay: 290
            travel: 80

            Item {
                width: 320
                height: 58

                Rectangle {
                    id: box
                    property real nudge: 0
                    property real squish: 0
                    anchors.centerIn: parent
                    anchors.horizontalCenterOffset: nudge
                    width: root.done ? 74 : (root.checking ? 150 : 320)
                    height: root.done ? 74 : 58
                    radius: height / 2
                    color: root.done ? root.accent : root.field
                    border.width: root.done ? 0 : 3
                    border.color: root.failed ? root.error : (root.checking ? root.accent : root.field)
                    transform: Scale {
                        origin.x: box.width / 2
                        origin.y: box.height / 2
                        xScale: 1 + box.squish
                        yScale: 1 - box.squish
                    }

                    Behavior on width { NumberAnimation { duration: root.calm ? 1 : 340; easing.type: Easing.BezierSpline; easing.bezierCurve: root.swell } }
                    Behavior on height { NumberAnimation { duration: root.calm ? 1 : 340; easing.type: Easing.BezierSpline; easing.bezierCurve: root.pop } }
                    Behavior on color { ColorAnimation { duration: 180 } }
                    Behavior on border.color { ColorAnimation { duration: 180 } }

                    SequentialAnimation {
                        id: shake
                        NumberAnimation { target: box; property: "nudge"; to: -18; duration: 50 }
                        NumberAnimation { target: box; property: "nudge"; to: 15; duration: 80 }
                        NumberAnimation { target: box; property: "nudge"; to: -9; duration: 75 }
                        NumberAnimation { target: box; property: "nudge"; to: 5; duration: 70 }
                        NumberAnimation { target: box; property: "nudge"; to: 0; duration: 70 }
                    }

                    SequentialAnimation {
                        id: tap
                        NumberAnimation { target: box; property: "squish"; to: 0.045; duration: 55 }
                        NumberAnimation { target: box; property: "squish"; to: 0; duration: 220; easing.type: Easing.OutBack }
                    }

                    // unseen; the dots stand for it
                    TextInput {
                        id: password
                        opacity: 0
                        focus: true
                        readOnly: root.checking || root.wrong || root.done
                        echoMode: TextInput.Password
                        onTextEdited: {
                            root.failed = false
                            if (!root.calm)
                                tap.restart()
                        }
                        onTextChanged: {
                            while (dots.count < text.length)
                                dots.append({})
                            if (dots.count > text.length)
                                dots.remove(text.length, dots.count - text.length)
                        }
                        onAccepted: root.login()
                        Component.onCompleted: forceActiveFocus()
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: password.forceActiveFocus()
                    }

                    ListModel { id: dots }

                    Text {
                        anchors.centerIn: parent
                        visible: !root.done && password.text.length === 0
                        text: root.failed ? "Nope, try again" : "Password"
                        font.family: root.font
                        font.pixelSize: 17
                        color: root.failed ? root.error : Qt.alpha(root.foreground, 0.6)
                    }

                    Item {
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 14
                        clip: true
                        visible: !root.done

                        Row {
                            // a long password keeps its newest end in view
                            x: width > parent.width ? parent.width - width : (parent.width - width) / 2
                            height: parent.height
                            spacing: 7

                            Repeater {
                                model: dots

                                Item {
                                    id: dot
                                    required property int index
                                    width: 13
                                    height: parent.height

                                    Ball {
                                        id: ball
                                        property real hop: 0
                                        property real fall: root.wrong ? 1 : 0
                                        place: dot.index
                                        y: (parent.height - height) / 2 + hop + (root.calm ? 0 : fall * 44)
                                        opacity: 1 - fall
                                        color: root.wrong ? root.error : root.dotColors[Math.max(0, dot.index) % 3]
                                        scale: 0

                                        Behavior on fall { NumberAnimation { duration: 320 + Math.max(0, dot.index) * 12; easing.type: Easing.InBack } }

                                        NumberAnimation on scale {
                                            to: 1
                                            duration: root.calm ? 1 : 260
                                            easing.type: Easing.BezierSpline
                                            easing.bezierCurve: root.pop
                                        }

                                        SequentialAnimation {
                                            running: root.checking && !root.calm
                                            loops: Animation.Infinite
                                            onStopped: ball.hop = 0
                                            PauseAnimation { duration: (Math.max(0, dot.index) % 6) * 70 }
                                            NumberAnimation { target: ball; property: "hop"; to: -11; duration: 170; easing.type: Easing.OutQuad }
                                            NumberAnimation { target: ball; property: "hop"; to: 0; duration: 210; easing.type: Easing.InQuad }
                                            PauseAnimation { duration: 420 - (Math.max(0, dot.index) % 6) * 70 }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // the tick, two round strokes
                    Item {
                        anchors.centerIn: parent
                        width: 36
                        height: 36
                        scale: root.done ? 1 : 0
                        rotation: root.done || root.calm ? 0 : -90
                        Behavior on scale { NumberAnimation { duration: root.calm ? 1 : 480; easing.type: Easing.BezierSpline; easing.bezierCurve: root.pop } }
                        Behavior on rotation { NumberAnimation { duration: root.calm ? 1 : 480; easing.type: Easing.BezierSpline; easing.bezierCurve: root.swell } }

                        Rectangle { x: 1; y: 20; width: 17; height: 7; radius: 3.5; rotation: 45; color: root.accentText }
                        Rectangle { x: 8; y: 15; width: 30; height: 7; radius: 3.5; rotation: -48; color: root.accentText }
                    }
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
            y: parent.height - height - 28 + root.sunk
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
            y: parent.height - height - 28 + root.sunk
            spacing: 28

            Quiet { visible: sddm.canSuspend; text: "Sleep"; onClicked: sddm.suspend() }
            Quiet { visible: sddm.canReboot; text: "Restart"; onClicked: sddm.reboot() }
            Quiet { visible: sddm.canPowerOff; text: "Shut down"; onClicked: sddm.powerOff() }
        }
    }

    // the goodbye: the tick has its moment, then the plain colour floods out of it
    Rectangle {
        id: flood
        property real size: 0
        x: root.width / 2 - size / 2
        y: root.height / 2 + 91 - size / 2
        width: size
        height: size
        radius: size / 2
        color: root.background
        border.width: size > 0 ? 12 : 0
        border.color: root.accent
    }

    SequentialAnimation {
        id: goodbye
        PauseAnimation { duration: root.calm ? 60 : 380 }
        NumberAnimation {
            target: flood
            property: "size"
            to: 2 * Math.hypot(root.width, root.height)
            duration: root.calm ? 1 : 520
            easing.type: Easing.InOutCubic
        }
    }

    // the same three balls the session starts with
    Row {
        anchors.centerIn: parent
        spacing: 14
        opacity: flood.size > root.width * 1.5 ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 180 } }

        Repeater {
            model: 3

            Ball {
                id: waiting
                required property int index
                property real hop: 0
                place: index
                width: 18
                height: 18
                transform: Translate { y: waiting.hop }

                SequentialAnimation {
                    running: root.done
                    loops: Animation.Infinite
                    PauseAnimation { duration: waiting.index * 90 }
                    NumberAnimation { target: waiting; property: "hop"; to: -22; duration: 230; easing.type: Easing.OutQuad }
                    NumberAnimation { target: waiting; property: "hop"; to: 0; duration: 270; easing.type: Easing.InQuad }
                    PauseAnimation { duration: 270 - waiting.index * 90 }
                }
            }
        }
    }
}
