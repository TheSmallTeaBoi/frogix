import QtQuick
import "."

/* One frogix option. Its control follows from the option's type, and what it
   shows is what the configuration file says, or else the default. */
Column {
    id: root

    required property var option       // one entry of `frogix-config list`
    required property var page
    required property string ident
    property bool open: false

    property bool raw: false           // edit this one as Nix after all

    readonly property var there: option.set
    readonly property bool mine: there !== null
    readonly property bool computed: option.computed !== null
    // something worked out in the file, or shaped unlike its control, is
    // edited as it is written
    readonly property string kind: raw || (mine && !fits(option.kind, there.value)) ? "nix" : option.kind
    readonly property var value: mine ? there.value : option.default
    readonly property string source: option.input && option.input !== "time" ? option.input : kind === "file" ? "file" : ""
    readonly property bool single: kind === "str" || kind === "file"
    readonly property bool time: single && option.input === "time"
    readonly property bool suggested: single && source !== ""
    readonly property bool long: single && typeof value === "string" && value.length > 40
    readonly property bool inline: kind === "bool" || (kind === "enum" && option.choices.length <= 3)
        || kind === "number" || kind === "package" || time || (single && !suggested && !long)
    // a default that cannot be copied into the file, such as frogix's own packages
    readonly property bool replaces: !mine && option.default === null && ["list", "packages"].includes(kind)
        && !["", "[ ]", "null"].includes(fallback)

    readonly property string written: {
        if (kind === "nix")
            return mine ? there.source : ""
        if (value === null || value === undefined)
            return ""
        if (kind === "list" || kind === "choices" || kind === "packages")
            return value.join(", ")
        if (kind === "icons")
            return value.map(e => e.icon).join("  ")
        if (kind === "attrs")
            return Object.keys(value).map(k => k + " = " + value[k]).join(", ")
        return String(value)
    }

    readonly property string fallback: option.shown === null ? "" : option.shown.trim()

    function fits(kind, v) {
        if (v === undefined)
            return false
        if (v === null)
            return true
        const words = a => Array.isArray(a) && a.every(x => typeof x === "string")
        if (kind === "list" || kind === "choices" || kind === "packages")
            return words(v)
        if (kind === "icons")
            return Array.isArray(v) && v.every(e => e && typeof e.icon === "string" && words(e.apps))
        if (kind === "attrs")
            return typeof v === "object" && !Array.isArray(v) && Object.values(v).every(x => typeof x !== "object")
        if (kind === "bool")
            return typeof v === "boolean"
        if (kind === "number")
            return typeof v === "number"
        return kind === "nix" || typeof v === "string"
    }

    function put(value) {
        page.write(ident, "--value", JSON.stringify(value))
    }

    function save(text) {
        if (kind === "nix")
            return text.trim().length > 0 ? page.write(ident, "--nix", text) : page.reset(ident)
        if (text.length === 0 && option.nullable)
            return page.reset(ident)
        if (kind === "package")
            return page.write(ident, "--packages", JSON.stringify(text.trim()))
        put(text)
    }

    function toggle(choice) {
        const now = value ?? []
        put(option.choices.filter(c => c === choice ? !now.includes(c) : now.includes(c)))
    }

    width: parent ? parent.width : 0

    Item {
        width: parent.width
        height: 54

        Rectangle {
            anchors.fill: parent
            radius: Colors.controlRadius
            color: hover.containsMouse ? Colors.cardHover : "transparent"
            Behavior on color { ColorAnimation { duration: Motion.quick } }
        }

        MouseArea {
            id: hover
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.open = !root.open
        }

        Rectangle {
            x: 6
            anchors.verticalCenter: parent.verticalCenter
            width: 6
            height: 6
            radius: 3
            visible: root.mine
            color: Colors.accent
        }

        Column {
            x: 20
            anchors.verticalCenter: parent.verticalCenter
            width: controls.x - x - 12

            Text {
                width: parent.width
                text: root.option.name
                elide: Text.ElideRight
                font.pixelSize: 14
                font.family: root.mine ? Look.boldFont : Qt.application.font.family
                font.weight: root.mine ? Font.Bold : Font.Normal
                color: Colors.fg
            }

            Text {
                width: parent.width
                text: root.computed ? "Worked out in your file, change it there" : root.option.summary
                elide: Text.ElideRight
                font.pixelSize: 12
                color: Colors.muted
            }
        }

        Row {
            id: controls
            anchors.right: parent.right
            anchors.rightMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8
            enabled: !root.computed
            opacity: enabled ? 1 : 0.45

            Toggle {
                visible: root.kind === "bool"
                on: root.value === true
                onToggled: root.page.write(root.ident, "--value", JSON.stringify(!on))
            }

            Loader {
                anchors.verticalCenter: parent.verticalCenter
                active: root.inline && root.kind === "enum"
                visible: active
                sourceComponent: Choice {
                    anchors.verticalCenter: undefined
                    options: root.option.choices.map(c => ({ key: c, label: String(c) }))
                    value: root.value
                    onChosen: key => root.page.write(root.ident, "--value", JSON.stringify(key))
                }
            }

            Loader {
                anchors.verticalCenter: parent.verticalCenter
                active: root.inline && (root.kind === "number" || root.time)
                visible: active
                sourceComponent: ConfigNumber {
                    value: root.value ?? null
                    min: root.option.min
                    max: root.option.max
                    whole: root.option.float !== true
                    time: root.time
                    optional: root.option.nullable === true
                    unit: root.option.unit ?? ""
                    onPicked: value => value === null ? root.page.reset(root.ident) : root.put(value)
                    onRefused: root.page.complain(root.option.name + (root.time ? " takes a time, as HH:MM." : " takes a number."))
                }
            }

            Loader {
                anchors.verticalCenter: parent.verticalCenter
                active: root.inline && !root.time && (root.single || root.kind === "package")
                visible: active
                sourceComponent: ConfigField {
                    width: 220
                    value: root.written
                    placeholder: root.kind === "package" ? (root.fallback || "A package name") : "Not set"
                    onCommitted: text => root.save(text)
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: !root.inline
                width: Math.min(implicitWidth, 190)
                text: (root.written || root.fallback || "Not set").replace(/\s+/g, " ")
                elide: Text.ElideRight
                font.pixelSize: 12
                color: Colors.muted
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: !root.inline
                text: root.open ? "\uf077" : "\uf078"
                font.family: "Maple Mono NF"
                font.pixelSize: 11
                color: Colors.muted
            }
        }
    }

    Loader {
        active: root.open
        visible: active
        x: 20
        width: parent.width - 32

        sourceComponent: Column {
            spacing: 8
            bottomPadding: 12

            Text {
                width: parent.width
                text: root.option.description
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                font.pixelSize: 12
                color: Colors.fg
            }

            Text {
                width: parent.width
                text: "frogix." + root.option.path.join(".") + (root.option.scope === "home" ? " (home)" : "") + ": " + root.option.type
                    + (root.fallback ? "\nDefault: " + root.fallback : "")
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                font.pixelSize: 11
                color: Colors.muted
            }

            Flow {
                width: parent.width
                spacing: 6
                visible: (root.kind === "enum" && !root.inline) || root.kind === "choices"
                enabled: !root.computed

                Repeater {
                    model: parent.visible ? root.option.choices : []

                    PushButton {
                        required property var modelData
                        anchors.verticalCenter: undefined
                        primary: root.kind === "choices" ? (root.value ?? []).includes(modelData) : modelData === root.value
                        text: String(modelData)
                        onClicked: root.kind === "choices" ? root.toggle(modelData) : root.put(modelData)
                    }
                }
            }

            Loader {
                width: parent.width
                active: root.suggested && !root.computed
                visible: active
                sourceComponent: ConfigSuggest {
                    source: root.source
                    value: root.written
                    placeholder: root.source === "file" || root.source === "dir" ? "Type a path, starting with /" : "Search, or type it"
                    onPicked: text => root.save(text)
                }
            }

            Text {
                width: parent.width
                visible: root.replaces
                text: "Anything added here replaces frogix's own list: " + root.fallback.replace(/\s+/g, " ")
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                maximumLineCount: 3
                elide: Text.ElideRight
                font.pixelSize: 12
                color: Colors.accent
            }

            Loader {
                width: parent.width
                active: (root.kind === "list" || root.kind === "packages") && !root.computed
                visible: active
                sourceComponent: ConfigList {
                    items: root.value ?? []
                    source: root.source
                    placeholder: root.kind === "packages" ? "A package name, as in pkgs.<name>" : "Add one and press Return"
                    onEdited: items => root.kind === "packages"
                        ? root.page.write(root.ident, "--packages", JSON.stringify(items))
                        : root.put(items)
                }
            }

            Loader {
                width: parent.width
                active: root.kind === "icons" && !root.computed
                visible: active
                sourceComponent: ConfigIcons {
                    entries: root.value ?? []
                    onEdited: entries => root.put(entries)
                }
            }

            Loader {
                width: parent.width
                active: root.kind === "attrs" && !root.computed
                visible: active
                sourceComponent: ConfigPairs {
                    values: root.value ?? ({})
                    onEdited: values => root.put(values)
                }
            }

            ConfigField {
                id: editor
                visible: !root.computed && (root.kind === "nix" || root.kind === "text" || (root.long && !root.suggested))
                width: parent.width
                multiline: true
                value: root.written
                placeholder: root.kind === "nix" ? "A Nix expression" : "Not set"
                onCommitted: text => root.save(text)
            }

            Row {
                spacing: 8

                PushButton {
                    anchors.verticalCenter: undefined
                    visible: editor.visible
                    enabled: editor.edited
                    primary: true
                    text: "Save"
                    onClicked: editor.commit()
                }

                PushButton {
                    anchors.verticalCenter: undefined
                    // for what the control cannot say, such as a variable
                    visible: !root.computed && root.option.kind !== "bool" && root.option.kind !== "nix"
                        && (root.raw || root.kind !== "nix")
                    text: root.raw ? "Back to the simple editor" : "Edit as Nix"
                    onClicked: root.raw = !root.raw
                }

                PushButton {
                    anchors.verticalCenter: undefined
                    visible: root.mine && !root.computed
                    text: "Remove from file"
                    onClicked: root.page.reset(root.ident)
                }
            }
        }
    }
}
