pragma Singleton

import QtQuick
import Quickshell
import "."

/* The shape of the bar, for whatever opens out of it. Attached, a panel hangs
   from the bar's lower edge and flares into it. Floating, there is no edge to
   join: the panel is the middle pill grown, rounded all round. */
Singleton {
    property bool floating: false
    property real pillWidth: 120    // the middle pill, shut

    // where a panel's top edge sits under the bar
    readonly property int top: floating ? Look.gap : Colors.barHeight
    readonly property int shutHeight: floating ? Colors.barHeight : 0
}
