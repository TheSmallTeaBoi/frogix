"""Remapped keys and buttons, kept in Input Remapper's own preset files.

Input Remapper does the work and its app can still open everything made here.
This shows its presets, adds and removes the simple ones (this key does that)
and leaves every other mapping in the file as it was.
"""

import json
import os
import re
import subprocess
import sys
from pathlib import Path

from evdev import ecodes

ROOT = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "input-remapper-2"
DECLARED = "frogix"  # the preset that holds what the configuration asks for
KEY, REL = ecodes.EV_KEY, ecodes.EV_REL
WHEEL = {
    "WHEEL_UP": (REL, ecodes.REL_WHEEL, 1),
    "WHEEL_DOWN": (REL, ecodes.REL_WHEEL, -1),
    "WHEEL_RIGHT": (REL, ecodes.REL_HWHEEL, 1),
    "WHEEL_LEFT": (REL, ecodes.REL_HWHEEL, -1),
}
# what is printed on the key, where the kernel's name does not say it
LABELS = {
    "WHEEL_UP": "Wheel up", "WHEEL_DOWN": "Wheel down", "WHEEL_LEFT": "Wheel left", "WHEEL_RIGHT": "Wheel right",
    "BTN_LEFT": "Left click", "BTN_RIGHT": "Right click", "BTN_MIDDLE": "Middle click",
    "BTN_SIDE": "Back button", "BTN_EXTRA": "Forward button", "BTN_FORWARD": "Mouse button 6",
    "BTN_BACK": "Mouse button 7", "BTN_TASK": "Mouse button 8",
    "KEY_LEFTCTRL": "Ctrl", "KEY_RIGHTCTRL": "Right Ctrl", "KEY_LEFTSHIFT": "Shift", "KEY_RIGHTSHIFT": "Right Shift",
    "KEY_LEFTALT": "Alt", "KEY_RIGHTALT": "Right Alt", "KEY_LEFTMETA": "Super", "KEY_RIGHTMETA": "Right Super",
    "KEY_CAPSLOCK": "Caps Lock", "KEY_ESC": "Escape", "KEY_PAGEUP": "Page Up", "KEY_PAGEDOWN": "Page Down",
    "KEY_SYSRQ": "Print Screen", "KEY_COMPOSE": "Menu", "KEY_PLAYPAUSE": "Play or pause", "KEY_NEXTSONG": "Next track",
    "KEY_PREVIOUSSONG": "Previous track", "KEY_VOLUMEUP": "Volume up", "KEY_VOLUMEDOWN": "Volume down", "KEY_MUTE": "Mute",
    "KEY_BACK": "Back", "KEY_FORWARD": "Forward", "KEY_BRIGHTNESSUP": "Brighter", "KEY_BRIGHTNESSDOWN": "Darker",
    "KEY_MINUS": "-", "KEY_EQUAL": "=", "KEY_LEFTBRACE": "[", "KEY_RIGHTBRACE": "]", "KEY_SEMICOLON": ";",
    "KEY_APOSTROPHE": "'", "KEY_GRAVE": "`", "KEY_BACKSLASH": "\\", "KEY_COMMA": ",", "KEY_DOT": ".", "KEY_SLASH": "/",
    "disable": "Nothing",
}  # fmt: skip
# whole axes, which only Input Remapper's own app can set up
MOVING = {
    ecodes.REL_X: "moving sideways", ecodes.REL_Y: "moving up or down",
    ecodes.REL_WHEEL: "scrolling", ecodes.REL_WHEEL_HI_RES: "scrolling",
    ecodes.REL_HWHEEL: "scrolling sideways", ecodes.REL_HWHEEL_HI_RES: "scrolling sideways",
}  # fmt: skip
MOVED = {ecodes.REL_X: "Pointer sideways", ecodes.REL_Y: "Pointer up or down"}
# Input Remapper's app writes X11 names
X11 = {
    "Control_L": "KEY_LEFTCTRL", "Control_R": "KEY_RIGHTCTRL", "Shift_L": "KEY_LEFTSHIFT", "Shift_R": "KEY_RIGHTSHIFT",
    "Alt_L": "KEY_LEFTALT", "Alt_R": "KEY_RIGHTALT", "Super_L": "KEY_LEFTMETA", "Super_R": "KEY_RIGHTMETA",
    "Return": "KEY_ENTER", "Escape": "KEY_ESC", "Prior": "KEY_PAGEUP", "Next": "KEY_PAGEDOWN",
}  # fmt: skip


def read(path, other):
    try:
        found = json.loads(path.read_text())
        return found if isinstance(found, type(other)) else other
    except (OSError, ValueError):
        return other


def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text(json.dumps(data, indent=4) + "\n")
    tmp.replace(path)


# ----------------------------------------------------------------- devices
def bits(text):
    """The kernel prints a set of codes as hex words, highest first."""
    return {i * 64 + b for i, word in enumerate(reversed(text.split())) for b in range(64) if int(word, 16) >> b & 1}


def devices():
    """Grouped and named the way Input Remapper does it (its groups.py), but
    from a file everybody may read."""
    parts = []
    for block in Path("/proc/bus/input/devices").read_text().split("\n\n"):
        event = re.search(r"\bevent\d+", block)
        if not event:
            continue
        text = {m[0]: m[1] for m in re.findall(r"^\w: (Name|Phys|Uniq)=(.*)$", block, re.M)}
        caps = {m[0]: bits(m[1]) for m in re.findall(r"^B: (EV|KEY|REL|ABS)=(.*)$", block, re.M)}
        name, phys = text.get("Name", "").strip('"'), text.get("Phys", "")
        if name == "Power Button" or phys.startswith("input-remapper") or not caps.keys() & {"KEY", "REL", "ABS"}:
            continue
        ids = re.search(r"^I: (.*) Version", block, re.M)
        parts.append((event[0], (ids and ids[1], text.get("Uniq"), phys.split("/")[0]), name, caps))

    grouped = {}
    for _, key, name, caps in sorted(parts, key=lambda p: "/dev/input/" + p[0]):
        grouped.setdefault(key, []).append((name, caps))

    found = {}
    for members in grouped.values():
        name = min((m[0] for m in members), key=len)
        key, n = name, 2
        while key in found:
            key, n = f"{name} {n}", n + 1
        have = {(KEY, c) for m in members for c in m[1].get("KEY", ())} | {(REL, c) for m in members for c in m[1].get("REL", ())}
        absolute = any(m[1].get("ABS") for m in members)
        kind = "other"
        if (KEY, ecodes.BTN_SOUTH) in have and absolute:
            kind = "gamepad"
        elif {(REL, ecodes.REL_X), (KEY, ecodes.BTN_LEFT)} <= have and not any({ecodes.KEY_A, ecodes.KEY_Z} <= m[1].get("KEY", set()) and not m[1].get("REL") for m in members):
            kind = "mouse"
        elif {(KEY, ecodes.KEY_A), (KEY, ecodes.KEY_Z)} <= have:
            kind = "keyboard"
        elif (REL, ecodes.REL_X) in have:
            kind = "mouse"
        # nothing says where it is plugged in, so it is made by a program
        virtual = not any(k for g, m in grouped.items() if m is members for k in g[1:])
        found[key] = {"virtual": virtual, "folder": re.sub(r'[/\\?%*:|"<>]', "_", name), "kind": kind, "have": have}
    return found


# ----------------------------------------------------------------- names
def code_name(type_, code, threshold=None):
    if type_ == REL:
        side = 1 if (threshold or 0) >= 0 else -1
        return next((n for n, w in WHEEL.items() if w == (type_, code, side)), None) if threshold else None
    names = ecodes.bytype.get(type_, {}).get(code) if type_ == KEY else None
    if isinstance(names, (list, tuple)):
        # BTN_LEFT is also BTN_MOUSE, KEY_MUTE also KEY_MIN_INTERESTING
        names = next((n for n in names if n in LABELS), names[0])
    return names


def printed():
    """code -> letter in the keyboard layout in use, if Input Remapper knows it"""
    return {code: name for name, code in read(ROOT / "xmodmap.json", {}).items() if len(name) == 1 and not name.isupper()}


def label(name, letters):
    if name in LABELS and len(LABELS[name]) > 1:
        return LABELS[name]
    if name.startswith("KEY_"):
        short = name[4:]
        if len(LABELS.get(name, short)) == 1:
            return letters.get(ecodes.ecodes.get(name), LABELS.get(name, short)).upper()
        return short if re.fullmatch(r"F\d+", short) else short.replace("_", " ").capitalize()
    if name.startswith("BTN_"):
        return name[4:].replace("_", " ").capitalize() + " button"
    return name.upper() if len(name) == 1 else name


def keys_of(symbol):
    """An output as a list of known names, or None if it is more than that."""
    names = [X11.get(p, p) for p in (p.strip() for p in (symbol or "").split("+"))]
    ok = all(n == "disable" or n in ecodes.ecodes or re.fullmatch(r"\w+", n) for n in names)
    return names if ok and names != [""] else None


def described(mapping, letters):
    source = [code_name(i.get("type"), i.get("code"), i.get("analog_threshold")) for i in mapping.get("input_combination", [])]
    out = keys_of(mapping.get("output_symbol"))
    if out is None and mapping.get("output_type") == KEY:
        out = [code_name(KEY, mapping.get("output_code"))]
    simple = bool(source) and all(source) and bool(out) and all(out)
    first = [
        label(s, letters) if s else (MOVING.get(i.get("code"), "movement") if i.get("type") == REL else "a stick or trigger")
        for s, i in zip(source, mapping.get("input_combination", []))
    ]
    code = mapping.get("output_code")
    if simple:
        to = " + ".join(label(o, letters) for o in out)
    elif mapping.get("output_type") == REL:
        to = MOVED.get(code) or MOVING.get(code, "Movement").capitalize()
        gain = mapping.get("gain", 1)
        to += f", {abs(gain):g} times" if abs(gain) != 1 else ""
    else:
        to = "Several steps" if mapping.get("output_symbol") else "Something else"
    title = " + ".join(first)
    return {
        "from": title[:1].upper() + title[1:],
        "to": mapping.get("name") or to,
        "simple": simple,
    }


def mapping(source, out):
    """source: [[type, code] or [type, code, direction]], out: a list of names"""
    combination = []
    for type_, code, *side in source:
        item = {"type": int(type_), "code": int(code)}
        if side:
            item["analog_threshold"] = int(side[0])
        combination.append(item)
    buttons = [n.startswith("BTN_") for n in out]
    target = "mouse" if all(buttons) else ("keyboard + mouse" if any(buttons) else "keyboard")
    return {"input_combination": combination, "target_uinput": target, "output_symbol": " + ".join(out), "mapping_type": "key_macro"}


def parse(names):
    found = []
    for name in (n.strip() for n in names.split("+")):
        if name in WHEEL:
            found.append(list(WHEEL[name]))
        elif name.startswith(("KEY_", "BTN_")) and name in ecodes.ecodes:
            found.append([KEY, ecodes.ecodes[name]])
        else:
            sys.exit(f"frogix.input.remaps: {name} is not a key or button")
    return found


# ----------------------------------------------------------------- presets
def control(*args):
    try:
        done = subprocess.run(["input-remapper-control", *args], capture_output=True, text=True, timeout=20)
        return done.returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


def config():
    return read(ROOT / "config.json", {})


def autoload(device, preset, version):
    data = config()
    data.setdefault("version", version)
    chosen = data.setdefault("autoload", {})
    if preset:
        chosen[device] = preset
    else:
        chosen.pop(device, None)
    write(ROOT / "config.json", data)


def start(device, preset):
    return control("--command", "start", "--device", device, "--preset", preset)


def stop(device):
    return control("--command", "stop", "--device", device)


class Remaps:
    def __init__(self, declared, version):
        self.declared, self.version = declared, version

    def find(self, device, change=True):
        found = devices().get(device)
        if not found:
            sys.exit(f"{device} is not connected")
        if change and device in self.declared:
            sys.exit(f"frogix.input.remaps.{json.dumps(device)} is set in the configuration")
        return found

    def list(self):
        now, letters, out = config().get("autoload", {}), printed(), []
        for key, d in devices().items():
            folder = ROOT / "presets" / d["folder"]
            presets = sorted(p.stem for p in folder.glob("*.json") if p.stat().st_size and (p.stem != DECLARED or key in self.declared))
            preset = now.get(key) if now.get(key) in presets else None
            if (d["kind"] == "other" or d["virtual"]) and not presets:
                continue
            maps = [described(m, letters) for m in read(folder / f"{preset}.json", [])] if preset else []
            out.append({"device": key, "kind": d["kind"], "preset": preset, "presets": presets, "locked": key in self.declared, "maps": maps})
        return sorted(out, key=lambda d: (not d["maps"], ["mouse", "keyboard", "gamepad", "other"].index(d["kind"]), d["device"].lower()))

    def use(self, device, preset):
        found = self.find(device)
        if preset and not (ROOT / "presets" / found["folder"] / f"{Path(preset).name}.json").exists():
            sys.exit(f"{device} has no preset called {preset}")
        autoload(device, preset, self.version)
        start(device, preset) if preset else stop(device)

    def edit(self, device, change):
        """Changes the preset in use, or makes the first one."""
        found = self.find(device)
        preset = config().get("autoload", {}).get(device) or "Default"
        path = ROOT / "presets" / found["folder"] / f"{preset}.json"
        if path.is_symlink():
            sys.exit(f"{preset} is made by the configuration")
        maps = read(path, [])
        maps = change(found, maps)
        write(path, maps)
        autoload(device, preset, self.version)
        if not (start(device, preset) if maps else stop(device)):
            sys.exit("Saved, but Input Remapper did not take it. It may not be running.")

    def add(self, device, source, out):
        source = json.loads(source)
        out = json.loads(out)
        out = [out] if isinstance(out, str) else [code_name(*o) for o in out]
        if not source or not out or not all(isinstance(n, str) and (n == "disable" or n in ecodes.ecodes) for n in out):
            sys.exit("That key has no name")

        def change(found, maps):
            if any((s[0], s[1]) not in found["have"] for s in source):
                sys.exit(f"That did not come from {device}")
            if source == [[KEY, ecodes.BTN_LEFT]]:
                sys.exit("The main click has to stay a click")
            new = mapping(source, out)

            def place(m):
                return sorted((i.get("type"), i.get("code"), i.get("analog_threshold") or 0) for i in m.get("input_combination", []))

            return [m for m in maps if place(m) != place(new)] + [new]

        self.edit(device, change)

    def remove(self, device, at):
        def change(_, maps):
            if not 0 <= int(at) < len(maps):
                sys.exit("That one is gone already")
            return maps[: int(at)] + maps[int(at) + 1 :]

        self.edit(device, change)

    def pause(self, device):
        """The real keys come through while one is being recorded."""
        self.find(device)
        stop(device)

    def resume(self, device):
        preset = config().get("autoload", {}).get(device)
        if preset:
            start(device, preset)

    def apply(self):
        """Presets for what the configuration asks for, and none for the rest."""
        connected, now = devices(), config().get("autoload", {})
        for device, wanted in self.declared.items():
            folder = connected.get(device, {}).get("folder") or re.sub(r'[/\\?%*:|"<>]', "_", device)
            path = ROOT / "presets" / folder / f"{DECLARED}.json"
            maps = []
            for source, out in wanted.items():
                names = [n.strip() for n in out.split("+")]
                if names != ["disable"]:
                    parse(out)
                maps.append(mapping(parse(source), names))
            if read(path, []) == maps and now.get(device) == DECLARED:
                continue
            write(path, maps)
            autoload(device, DECLARED, self.version)
            if device in connected:
                start(device, DECLARED)
        for path in ROOT.glob(f"presets/*/{DECLARED}.json"):
            for device in [d for d, p in now.items() if p == DECLARED and d not in self.declared]:
                autoload(device, None, self.version)
                stop(device)
            if not any(re.sub(r'[/\\?%*:|"<>]', "_", re.sub(r" \d+$", "", d)) == path.parent.name or re.sub(r'[/\\?%*:|"<>]', "_", d) == path.parent.name for d in self.declared):
                path.unlink()
