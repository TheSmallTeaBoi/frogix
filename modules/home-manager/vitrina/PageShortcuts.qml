import QtQuick
import "."

Column {
    id: root
    required property var host

    spacing: 20

    function keycap(k) {
        const names = { mod: "Super", "super": "Super", ctrl: "Ctrl", shift: "Shift", enter: "Enter", tab: "Tab", print: "Print Screen",
            left: "\u2190", right: "\u2192", pgup: "Page Up", pgdn: "Page Down", minus: "-", wheel: "Scroll" }
        return names[k] ?? (k.startsWith("xf86") ? k.slice(4) : k.toUpperCase())
    }

    Repeater {
        model: root.host.hotkeyGroups

        SetGroup {
            id: group
            required property var modelData
            title: modelData.name.charAt(0).toUpperCase() + modelData.name.slice(1)

            Repeater {
                // media keys carry their own label on the keyboard
                model: group.modelData.items.filter(i => !i.key.startsWith("xf86"))

                SetRow {
                    id: line
                    required property var modelData
                    height: 40
                    title: modelData.label

                    Repeater {
                        model: line.modelData.key.split(" / ")

                        Row {
                            id: combo
                            required property string modelData
                            required property int index
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 4

                            Text {
                                visible: combo.index > 0
                                anchors.verticalCenter: parent.verticalCenter
                                rightPadding: 4
                                text: "or"
                                font.pixelSize: 12
                                color: Colors.muted
                            }

                            Repeater {
                                model: combo.modelData.split("+")

                                Rectangle {
                                    id: cap
                                    required property string modelData
                                    width: Math.max(26, capText.implicitWidth + 14)
                                    height: 24
                                    radius: 8
                                    color: Colors.cardHover

                                    Text {
                                        id: capText
                                        anchors.centerIn: parent
                                        text: root.keycap(cap.modelData)
                                        font.pixelSize: 12
                                        font.family: Look.boldFont
                                        font.weight: Font.Bold
                                        color: Colors.fg
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
