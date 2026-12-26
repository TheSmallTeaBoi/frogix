import QtQuick
import "."

Column {
    id: root
    required property var host
    // apps with something waiting, plus the ones already silenced
    readonly property var apps: {
        const names = host.notifApps.concat(host.mutedApps)
        const seen = {}
        return names.filter(n => {
            const k = String(n).toLowerCase()
            return k.length > 0 && !seen[k] && (seen[k] = true)
        }).sort((a, b) => a.localeCompare(b))
    }

    spacing: 20

    SetGroup {
        note: "While Quiet is on, notifications wait in the menu instead of popping up."

        SetRow {
            icon: "\uf1f6"
            title: "Quiet"

            Toggle {
                on: root.host.dnd
                onToggled: root.host.setDnd(!root.host.dnd)
            }
        }
    }

    SetGroup {
        title: "Apps that may pop up"

        SetRow {
            visible: root.apps.length === 0
            title: "Apps appear here once they send a notification"
        }

        Repeater {
            model: root.apps

            SetRow {
                id: app
                required property string modelData
                title: modelData

                Toggle {
                    on: !root.host.mutedApps.some(a => a.toLowerCase() === app.modelData.toLowerCase())
                    onToggled: root.host.toggleAppMute(app.modelData)
                }
            }
        }
    }
}
