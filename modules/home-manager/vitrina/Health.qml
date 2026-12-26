import QtQuick

/* How the computer is doing, as one line. */
QtObject {
    property var about: ({})
    property int cpu: 0
    property int ram: 0
    property string temp: "-"

    readonly property var systemDisk: (about.disks ?? []).find(d => d.system) ?? null
    readonly property string problem: {
        if (systemDisk && systemDisk.free < systemDisk.total * 0.07)
            return "Almost out of space"
        if (ram >= 92)
            return "Almost out of memory"
        return temp !== "-" && Number(temp) >= 90 ? "Running hot" : ""
    }
    readonly property bool trouble: problem.length > 0
    readonly property string verdict: trouble ? problem : (cpu >= 85 ? "Working hard" : "Running well")
}
