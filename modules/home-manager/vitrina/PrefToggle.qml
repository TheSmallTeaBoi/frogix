import QtQuick
import "."

/* A setting that is on or off. */
SetRow {
    id: root

    Toggle {
        on: root.host.pref(root.pref) === true
        onToggled: root.host.setPref(root.pref, !on)
    }
}
