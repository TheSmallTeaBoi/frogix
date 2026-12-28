pragma Singleton

import QtQuick
import Quickshell

/* frogix.look. vitrina.nix writes this file again with the configured values;
   these are the defaults, for running the folder as it is. */
Singleton {
    readonly property int windowRadius: 16
    readonly property int panelRadius: 28
    readonly property int cardRadius: 20
    readonly property int controlRadius: 14
    readonly property int gap: 6
    readonly property int barHeight: 28
    readonly property int frame: 4
    readonly property string uiFont: "sans-serif"
    readonly property string boldFont: "sans-serif"
}
