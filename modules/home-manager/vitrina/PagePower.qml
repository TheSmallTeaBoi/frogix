import QtQuick
import "."

Column {
    id: root
    required property var host

    spacing: 20

    function time(m) {
        return m === 0 ? "Never" : (m % 60 === 0 ? (m === 60 ? "1 hour" : m / 60 + " hours") : (m === 1 ? "1 minute" : m + " minutes"))
    }

    component After: Picker {
        host: root.host
        options: {
            // whatever is set now belongs in the list too
            const steps = [1, 2, 3, 5, 8, 10, 15, 20, 25, 30, 45, 60, 120, 180]
            if (value > 0 && !steps.includes(value))
                steps.push(value)
            return steps.sort((a, b) => a - b).concat([0]).map(m => ({ key: m, label: root.time(m) }))
        }
    }

    SetGroup {
        title: "When you are away"
        note: "Videos and games keep the screen on. So does Stay awake in the menu."

        After { pref: "idle.lock"; title: "Lock after" }
        After { pref: "idle.screenOff"; title: "Turn off the screen after" }
        After { pref: "idle.sleep"; title: "Sleep after" }
    }

    SetGroup {
        title: "Now"

        SetRow {
            title: "Stay awake"
            note: "Until you turn it off again"

            Toggle {
                on: root.host.caffeine
                onToggled: root.host.toggleCaffeine()
            }
        }
    }
}
