import QtQuick
import "."

Column {
    id: root
    required property var host

    spacing: 20
    Component.onCompleted: host.refreshLists()

    SetGroup {
        title: "Open with"

        Repeater {
            model: [
                { key: "web", label: "Links" }, { key: "files", label: "Folders" }, { key: "images", label: "Pictures" },
                { key: "video", label: "Videos" }, { key: "music", label: "Music" }, { key: "documents", label: "PDF documents" },
                { key: "text", label: "Text and code" }, { key: "archives", label: "Archives" }
            ]

            Picker {
                required property var modelData
                host: root.host
                pref: "xdg.apps." + modelData.key
                title: modelData.label
                empty: "Nothing chosen"
                options: (root.host.lists.opens[modelData.key] ?? []).map(a => ({ key: a[0], label: a[1] }))
            }
        }
    }

    SetGroup {
        title: "Open when you log in"

        Repeater {
            model: root.host.lists.startup

            SetRow {
                id: app
                required property var modelData
                title: modelData.name
                locked: modelData.locked

                PushButton {
                    visible: !app.locked
                    text: "Remove"
                    onClicked: root.host.setStartup("remove", app.modelData.id)
                }
            }
        }

        Picker {
            title: "Add an app"
            options: {
                const there = root.host.lists.startup.map(a => a.id)
                return root.host.lists.apps.filter(a => !there.includes(a[0])).map(a => ({ key: a[0], label: a[1] }))
            }
            onChosen: (key) => root.host.setStartup("add", key)
        }
    }
}
