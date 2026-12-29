import QtQuick
import "."

Column {
    id: root
    required property var host

    spacing: 20
    Component.onCompleted: Wp.refresh()

    component Volume: SetRow {
        id: volume
        property real level: 0
        property bool muted: false
        signal moved(real v)
        signal muteToggled()
        title: muted ? "Muted" : Math.round(level * 100) + "%"

        Slider {
            width: 280
            anchors.verticalCenter: parent.verticalCenter
            value: volume.level
            muted: volume.muted
            onMoved: (v) => volume.moved(v)
        }

        PushButton {
            text: volume.muted ? "Unmute" : "Mute"
            width: 82
            onClicked: volume.muteToggled()
        }
    }

    component Devices: Repeater {
        id: devices
        property string chosen: ""
        property string glyph: ""

        SetRow {
            required property var modelData
            icon: devices.glyph
            current: modelData.name === devices.chosen || String(modelData.id) === devices.chosen
            title: modelData.label ?? modelData.desc ?? modelData.name
            clickable: !current
            onClicked: Wp.setDefault(modelData.id)

            Text {
                visible: parent.parent.current
                anchors.verticalCenter: parent.verticalCenter
                text: "\uf00c"
                font.family: "Maple Mono NF"
                font.pixelSize: 13
                color: Colors.accent
            }
        }
    }

    SetGroup {
        title: "Lyrics"

        PrefToggle {
            host: root.host
            pref: "vitrina.extraLyrics"
            title: "More lyrics sources"
            note: "Sends song titles to NetEase, Kugou, BetterLyrics and GitHub"
        }
    }

    SetGroup {
        title: "Speakers and headphones"

        Volume {
            icon: "\uf028"
            level: Wp.sinkVol
            muted: Wp.sinkMuted
            onMoved: (v) => Wp.setSinkVolume(v)
            onMuteToggled: Wp.toggleSinkMute()
        }

        Devices {
            model: Wp.sinks
            chosen: Wp.defaultSink
            glyph: "\uf025"
        }
    }

    SetGroup {
        title: "Microphone"

        Volume {
            icon: "\uf130"
            level: Wp.sourceVol
            muted: Wp.sourceMuted
            onMoved: (v) => Wp.setSourceVolume(v)
            onMuteToggled: Wp.toggleSourceMute()
        }

        Devices {
            model: Wp.sources
            chosen: Wp.defaultSource
            glyph: "\uf130"
        }
    }

    SetGroup {
        visible: Wp.sinkInputs.length > 0
        title: "Apps playing sound"

        Repeater {
            model: Wp.sinkInputs

            SetRow {
                id: app
                required property var modelData
                title: modelData.name

                Slider {
                    width: 280
                    anchors.verticalCenter: parent.verticalCenter
                    value: app.modelData.vol
                    muted: app.modelData.muted
                    onMoved: (v) => Wp.setSinkInputVolume(app.modelData.id, v)
                }

                PushButton {
                    text: app.modelData.muted ? "Unmute" : "Mute"
                    width: 82
                    onClicked: Wp.toggleSinkInputMute(app.modelData.id)
                }
            }
        }
    }
}
