import QtQuick
import "."

/* What one screen shows while locked. The main screen gets the wallpaper, the
   clock and the password; the others stay black. Lock.qml draws it both on the
   lock surface and in the overlays that bring it in and take it away, so the
   two must look the same from the same `ctl`. */
Item {
    id: face

    required property var ctl
    property bool main: true

    readonly property bool done: ctl.phase === "done"
    readonly property bool checking: ctl.phase === "checking"
    readonly property bool wrong: ctl.phase === "wrong"
    readonly property var dotColors: [Colors.accent, Colors.second, Colors.third]

    Rectangle {
        anchors.fill: parent
        color: face.main ? Colors.bg : "black"
    }

    Item {
        anchors.fill: parent
        visible: face.main

        Image {
            anchors.fill: parent
            // held by ctl, so every face of one lock shows the same moment
            scale: 1 + 0.07 * face.ctl.drift
            source: face.main && face.ctl.wallpaper ? "file://" + face.ctl.wallpaper : ""
            sourceSize: Qt.size(face.width, face.height)
            fillMode: Image.PreserveAspectCrop
        }

        Rectangle {
            anchors.fill: parent
            color: Qt.alpha(Colors.bg, 0.55)
        }

        Row {
            id: clock
            anchors.horizontalCenter: parent.horizontalCenter
            y: parent.height / 2 - 150 - height / 2

            Repeater {
                model: 5

                Arrive {
                    id: digit
                    required property int index
                    readonly property string value: face.ctl.time.charAt(index)

                    here: face.ctl.shown && !face.done
                    animate: !face.ctl.instant
                    delay: index * 55
                    travel: -120
                    onValueChanged: if (face.ctl.shown) hop.restart()

                    Text {
                        id: glyph
                        text: digit.value
                        font.family: Look.boldFont
                        font.weight: Font.Black
                        font.pixelSize: 172
                        color: digit.index === 2 ? Colors.accent : Colors.fg
                    }

                    SequentialAnimation {
                        id: sway
                        PauseAnimation { duration: digit.index * 110 }
                        NumberAnimation { target: glyph; property: "y"; to: -10; duration: 450; easing.type: Easing.InOutSine }
                        NumberAnimation { target: glyph; property: "y"; to: 0; duration: 650; easing.type: Easing.InOutSine }
                    }

                    Connections {
                        target: Motion
                        function onBeat() { if (face.ctl.shown && !hop.running) sway.restart() }
                    }

                    SequentialAnimation {
                        id: hop
                        NumberAnimation { target: glyph; property: "y"; to: Motion.calm ? 0 : -24; duration: 140; easing.type: Easing.OutQuad }
                        NumberAnimation { target: glyph; property: "y"; to: 0; duration: 420; easing.type: Easing.OutBounce }
                    }
                }
            }
        }

        Arrive {
            anchors.horizontalCenter: parent.horizontalCenter
            y: parent.height / 2 - 40 - height / 2
            here: face.ctl.shown && !face.done
            animate: !face.ctl.instant
            delay: 230
            curve: Motion.pop

            Rectangle {
                width: day.implicitWidth + 36
                height: 42
                radius: 21
                color: Qt.alpha(Colors.card, 0.85)

                Text {
                    id: day
                    anchors.centerIn: parent
                    text: face.ctl.date
                    font.family: Look.uiFont
                    font.pixelSize: 21
                    color: Colors.fg
                }
            }
        }

        Arrive {
            id: field
            x: (parent.width - 320) / 2
            y: parent.height / 2 + 41
            width: 320
            height: 58
            here: face.ctl.shown || face.done
            animate: !face.ctl.instant
            delay: 290
            travel: 80

            Item {
                width: 320
                height: 58

                Rectangle {
                    id: pill
                    property real nudge: 0
                    property real squish: 0
                    anchors.centerIn: parent
                    anchors.horizontalCenterOffset: nudge
                    width: face.done ? 74 : (face.checking ? 150 : 320)
                    height: face.done ? 74 : 58
                    radius: height / 2
                    color: face.done ? Colors.accent : Colors.card
                    border.width: face.done ? 0 : 3
                    border.color: face.wrong || face.ctl.failed ? Colors.danger
                                : (face.checking ? Colors.accent : Colors.card)
                    transform: Scale {
                        origin.x: pill.width / 2
                        origin.y: pill.height / 2
                        xScale: 1 + pill.squish
                        yScale: 1 - pill.squish
                    }

                    Behavior on width { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.swell } }
                    Behavior on height { NumberAnimation { duration: Motion.move; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop } }
                    Behavior on color { ColorAnimation { duration: Motion.fade } }
                    Behavior on border.color { ColorAnimation { duration: Motion.fade } }

                    Text {
                        anchors.centerIn: parent
                        visible: !face.done && face.ctl.password.length === 0
                        text: face.ctl.failed ? "Nope, try again" : "Password"
                        font.family: Look.uiFont
                        font.pixelSize: 17
                        color: face.ctl.failed ? Colors.danger : Qt.alpha(Colors.fg, 0.6)
                    }

                    Item {
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 14
                        clip: true
                        visible: !face.done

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

                                    Rectangle {
                                        id: ball
                                        property real hop: 0
                                        property real fall: face.wrong ? 1 : 0
                                        width: 13
                                        height: 13
                                        radius: 6.5
                                        y: (parent.height - height) / 2 + hop + (Motion.calm ? 0 : fall * 44)
                                        opacity: 1 - fall
                                        color: face.wrong ? Colors.danger : face.dotColors[dot.index % 3]
                                        scale: 0

                                        Behavior on fall { NumberAnimation { duration: 320 + dot.index * 12; easing.type: Easing.InBack } }

                                        NumberAnimation on scale {
                                            to: 1
                                            duration: Motion.calm ? 1 : 260
                                            easing.type: Easing.BezierSpline
                                            easing.bezierCurve: Motion.pop
                                        }

                                        SequentialAnimation {
                                            running: face.checking && !Motion.calm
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
                        scale: face.done ? 1 : 0
                        rotation: face.done || Motion.calm ? 0 : -90
                        Behavior on scale { NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.pop } }
                        Behavior on rotation { NumberAnimation { duration: Motion.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: Motion.swell } }

                        Rectangle { x: 1; y: 20; width: 17; height: 7; radius: 3.5; rotation: 45; color: Colors.accentText }
                        Rectangle { x: 8; y: 15; width: 30; height: 7; radius: 3.5; rotation: -48; color: Colors.accentText }
                    }
                }
            }

            SequentialAnimation {
                id: shake
                NumberAnimation { target: pill; property: "nudge"; to: -18; duration: 50 }
                NumberAnimation { target: pill; property: "nudge"; to: 15; duration: 80 }
                NumberAnimation { target: pill; property: "nudge"; to: -9; duration: 75 }
                NumberAnimation { target: pill; property: "nudge"; to: 5; duration: 70 }
                NumberAnimation { target: pill; property: "nudge"; to: 0; duration: 70 }
            }

            SequentialAnimation {
                id: tap
                NumberAnimation { target: pill; property: "squish"; to: 0.045; duration: 55 }
                NumberAnimation { target: pill; property: "squish"; to: 0; duration: 220; easing.type: Easing.OutBack }
            }
        }
    }

    ListModel { id: dots }

    function syncDots() {
        const want = ctl.password.length
        while (dots.count < want)
            dots.append({})
        if (dots.count > want)
            dots.remove(want, dots.count - want)
    }

    Component.onCompleted: syncDots()

    Connections {
        target: face.ctl
        function onPasswordChanged() {
            face.syncDots()
            if (face.ctl.password.length > 0 && !Motion.calm)
                tap.restart()
        }
    }

    onWrongChanged: if (wrong && !Motion.calm) shake.restart()
}
