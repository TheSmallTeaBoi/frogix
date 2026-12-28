"""Keeps what is chosen in the Settings app and hands it to the programs.

frogix-settings dump                 every setting, and which ones are locked
frogix-settings lists                installed apps, startup apps, layouts
frogix-settings get KEY
frogix-settings set KEY JSON ...     change settings (KEY JSON pairs)
frogix-settings screen NAME JSON     mode, scale, transform, x, y ({} forgets)
frogix-settings startup add|remove ID
frogix-settings launch ID            start an app by its desktop file
frogix-settings remap list           devices and their remapped keys
frogix-settings remap add DEVICE FROM TO | remove DEVICE N | use DEVICE PRESET
frogix-settings remap pause|resume DEVICE
frogix-settings apply                write everything again, after a rebuild
frogix-settings idle                 run hypridle with the chosen times

FROGIX_SETTINGS names the manifest made by settings.nix: the values from the
configuration and which of them are locked. A locked value always wins here,
whatever settings.json says.
"""

import configparser
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

HOME = Path.home()
CONFIG = Path(os.environ.get("XDG_CONFIG_HOME") or HOME / ".config")
MINE = CONFIG / "frogix"
STORE = MINE / "settings.json"
AUTOSTART = CONFIG / "autostart"
MANIFEST = json.loads(Path(os.environ["FROGIX_SETTINGS"]).read_text())
KNOBS = MANIFEST["knobs"]


def load():
    try:
        store = json.loads(STORE.read_text())
        return store if isinstance(store, dict) else {}
    except (OSError, ValueError):
        return {}


def write(path, text):
    try:
        if path.read_text() == text:
            return False
    except OSError:
        pass
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text(text)
    tmp.replace(path)
    return True


def save(store):
    write(STORE, json.dumps(store, indent=2, sort_keys=True) + "\n")


def fits(key, value):
    """Whether a stored value can stand in for the configuration's."""
    given = KNOBS[key]["value"]
    if key.startswith("xdg.apps."):
        return value is None or isinstance(value, str)
    if isinstance(given, bool) or isinstance(value, bool):
        return isinstance(given, bool) and isinstance(value, bool)
    if isinstance(given, (int, float)):
        return isinstance(value, (int, float))
    return isinstance(value, str)


# niri would refuse these with a page of text
LIMITS = {
    "input.mouse.speed": (-1, 1),
    "input.touchpad.speed": (-1, 1),
    "input.keyboard.repeatDelay": (100, 2000),
    "input.keyboard.repeatRate": (1, 200),
    "daylight.warmth": (2500, 6000),
    "idle.lock": (0, 1440),
    "idle.screenOff": (0, 1440),
    "idle.sleep": (0, 1440),
}


def value(key, store):
    knob = KNOBS[key]
    chosen = store.get("values", {})
    if not knob["locked"] and key in chosen and fits(key, chosen[key]):
        return chosen[key]
    return knob["value"]


def run(*command, **more):
    try:
        return subprocess.run(command, capture_output=True, text=True, **more)
    except OSError as error:
        return subprocess.CompletedProcess(command, 127, "", str(error))


# ----------------------------------------------------------------- niri
def literal(v):
    if v is None or isinstance(v, bool):
        return {None: "null", True: "true", False: "false"}[v]
    if isinstance(v, (int, float)):
        return repr(v)
    return json.dumps(v, ensure_ascii=False)


def kdl(name, v, depth=0):
    """Nix-style niri settings (_args, _props, children) as KDL."""
    pad = "\t" * depth
    if isinstance(v, list):
        if any(isinstance(x, (dict, list)) for x in v):
            return "".join(kdl(name, x, depth) for x in v)
        return f"{pad}{name} {' '.join(map(literal, v))}\n"
    if not isinstance(v, dict):
        return f"{pad}{name} {literal(v)}\n"
    head = [name, *map(literal, v.get("_args", []))]
    head += [f"{k}={literal(x)}" for k, x in v.get("_props", {}).items()]
    inside = "".join(kdl(k, x, depth + 1) for child in v.get("_children", []) for k, x in child.items())
    inside += "".join(kdl(k, x, depth + 1) for k, x in v.items() if k not in ("_args", "_props", "_children"))
    return f"{pad}{' '.join(head)}" + (f" {{\n{inside}{pad}}}\n" if inside else "\n")


def install(name, text):
    """niri starts with its default config if any part of ours is broken, so
    nothing goes in that it does not accept."""
    header = "// written by the Settings app\n"
    with tempfile.NamedTemporaryFile("w", suffix=".kdl") as f:
        f.write(text)
        f.flush()
        check = run("niri", "validate", "-c", f.name)
    if check.returncode not in (0, 127):
        sys.exit(f"niri refuses {name}:\n{check.stderr}{text}")
    write(MINE / name, header + text)


def flag(section, name, on):
    section.pop(name, None)
    if on:
        section[name] = {}


def write_input(store):
    def get(key):
        return value("input." + key, store)

    base = MANIFEST["input"]
    parts = {}
    changed = {k.split(".")[1] for k in store.get("values", {}) if k.startswith("input.") and k in KNOBS and not KNOBS[k]["locked"]}

    # niri swaps each of these sections as a whole, so start from the full one
    if "mouse" in changed:
        mouse = parts["mouse"] = dict(base.get("mouse", {}))
        mouse["accel-speed"] = get("mouse.speed")
        mouse["accel-profile"] = "adaptive" if get("mouse.acceleration") else "flat"
        flag(mouse, "natural-scroll", get("mouse.naturalScroll"))
        flag(mouse, "left-handed", get("mouse.leftHanded"))
    if "touchpad" in changed:
        pad = parts["touchpad"] = dict(base.get("touchpad", {}))
        pad["accel-speed"] = get("touchpad.speed")
        flag(pad, "tap", get("touchpad.tap"))
        flag(pad, "natural-scroll", get("touchpad.naturalScroll"))
        flag(pad, "dwt", get("touchpad.ignoreWhileTyping"))
    if "keyboard" in changed:
        board = parts["keyboard"] = dict(base.get("keyboard", {}))
        xkb = board["xkb"] = dict(board.get("xkb", {}))
        xkb["layout"] = get("keyboard.layout")
        keep = [o for o in xkb.get("options", "").split(",") if o and o not in ("ctrl:nocaps", "caps:escape")]
        caps = {"ctrl": ["ctrl:nocaps"], "escape": ["caps:escape"]}.get(get("keyboard.capsLock"), [])
        xkb["options"] = ",".join(keep + caps)
        board["repeat-delay"] = int(get("keyboard.repeatDelay"))
        board["repeat-rate"] = int(get("keyboard.repeatRate"))
    if not KNOBS["input.focusFollowsMouse"]["locked"] and get("focusFollowsMouse"):
        parts["focus-follows-mouse"] = {}

    text = kdl("input", parts) if parts else ""
    if value("look.reduceMotion", store):
        text += "animations {\n\toff\n}\n"
    install("niri.kdl", text)


def declared(name):
    """The screen's block in the configuration, found the way niri does it."""
    names = [n.lower() for n in name.split("|") if n]
    for output in MANIFEST["outputs"]:
        if str((output.get("_args") or [""])[0]).lower() in names:
            return output
    return {}


def write_screens(store):
    text = ""
    for name, chosen in store.get("screens", {}).items():
        base = declared(name)
        block = {k: v for k, v in base.items()}
        for key in ("mode", "scale", "transform"):
            if key in chosen and key not in base:
                block[key] = chosen[key]
        if "x" in chosen and "y" in chosen and "position" not in base:
            block["position"] = {"_props": {"x": int(chosen["x"]), "y": int(chosen["y"])}}
        if {k for k in block if k != "_args"} == {k for k in base if k != "_args"}:
            continue  # nothing left that the configuration has not decided
        block["_args"] = base.get("_args") or [name.split("|")[0]]
        text += kdl("output", block)
    install("screens.kdl", text)


# ----------------------------------------------------------------- apps
def data_dirs():
    first = os.environ.get("XDG_DATA_HOME") or str(HOME / ".local/share")
    rest = os.environ.get("XDG_DATA_DIRS") or "/run/current-system/sw/share"
    return [Path(d) for d in [first, *rest.split(":")] if d]


def desktop(path):
    parser = configparser.RawConfigParser(strict=False, delimiters=("=",), comment_prefixes=("#",))
    parser.optionxform = str
    try:
        parser.read(path, encoding="utf-8")
        return dict(parser["Desktop Entry"])
    except (OSError, KeyError, UnicodeDecodeError, configparser.Error):
        return None


def installed():
    apps = {}
    for folder in data_dirs():
        root = folder / "applications"
        for path in sorted(root.rglob("*.desktop")):
            name = str(path.relative_to(root)).replace("/", "-")
            if name in apps:
                continue
            entry = desktop(path)
            if entry and entry.get("Type", "Application") == "Application" and entry.get("Exec"):
                apps[name] = entry
    return apps


def shown(entry):
    return "true" not in (entry.get("NoDisplay"), entry.get("Hidden"))


def write_apps(store):
    lines = []
    for kind, types in MANIFEST["types"].items():
        key = "xdg.apps." + kind
        chosen = value(key, store)
        if chosen and chosen != KNOBS[key]["value"]:
            lines += [f"{t}={chosen};" for t in types]
    # the desktop's own list goes before mimeapps.list, which is home-manager's
    path = CONFIG / "niri-mimeapps.list"
    if lines or path.exists():
        write(path, "[Default Applications]\n" + "".join(l + "\n" for l in lines))


def ours(path):
    return path.is_file() and not path.is_symlink()


def startup(action, name):
    path = AUTOSTART / Path(name).name
    if action == "remove":
        if ours(path):
            path.unlink()
        return
    entry = installed().get(name)
    if not entry:
        sys.exit(f"no such app: {name}")
    # by name: the app's own command can point into a store path that a later
    # rebuild cleans up
    me = f"/etc/profiles/per-user/{os.environ.get('USER', '')}/bin/frogix-settings"
    write(
        path,
        "[Desktop Entry]\nType=Application\n"
        f"Name={entry.get('Name', name)}\nIcon={entry.get('Icon', '')}\nExec={me} launch {name}\n",
    )


def launch(name):
    for folder in data_dirs():
        for path in (folder / "applications").rglob("*.desktop"):
            if str(path.relative_to(folder / "applications")).replace("/", "-") == name:
                os.execvp("gio", ["gio", "launch", str(path)])
    sys.exit(f"no such app: {name}")


def lists():
    apps = installed()

    def label(name):
        entry = apps.get(name)
        return entry.get("Name", name) if entry else name.removesuffix(".desktop") + " (not installed)"

    opens = {}
    for kind, types in MANIFEST["types"].items():
        # the first type stands for the group
        found = [n for n, e in apps.items() if types[0] in e.get("MimeType", "").split(";") and shown(e)]
        now = value("xdg.apps." + kind, load())
        opens[kind] = sorted({n: label(n) for n in found + ([now] if now else [])}.items(), key=lambda a: a[1].lower())

    begin = [{"id": n, "name": label(n).removesuffix(" (not installed)"), "locked": True} for n in MANIFEST["startup"]]
    for path in sorted(AUTOSTART.glob("*.desktop")):
        entry = desktop(path)
        if entry and shown(entry) and path.name not in MANIFEST["startup"]:
            begin.append({"id": path.name, "name": entry.get("Name", path.stem), "locked": not ours(path)})

    layouts, section = [], ""
    for line in Path(MANIFEST["layouts"]).read_text().splitlines():
        if line.startswith("!"):
            section = line[1:].strip()
        elif section == "layout" and line.strip():
            layouts.append(line.split(maxsplit=1))

    everything = sorted(((n, label(n)) for n, e in apps.items() if shown(e)), key=lambda a: a[1].lower())
    return {"opens": opens, "startup": begin, "apps": everything, "layouts": sorted(layouts, key=lambda l: l[1])}


# ----------------------------------------------------------------- idle
def idle():
    """hypridle has no way to reload, so it gets a fresh file on every start."""
    store, commands = load(), MANIFEST["idle"]
    text = "general {\n" + "".join(f"  {k} = {v}\n" for k, v in commands["general"].items()) + "}\n"
    for key, action in (("lock", "lock"), ("screenOff", "screenOff"), ("sleep", "sleep")):
        minutes = value("idle." + key, store)
        if minutes > 0 and commands[action].get("on-timeout"):
            text += f"listener {{\n  timeout = {int(minutes * 60)}\n"
            text += "".join(f"  {k} = {v}\n" for k, v in commands[action].items()) + "}\n"
    path = Path(os.environ["XDG_RUNTIME_DIR"]) / "frogix-hypridle.conf"
    write(path, text)
    os.execvp("hypridle", ["hypridle", "-c", str(path)])


# ----------------------------------------------------------------- commands
def dump():
    store = load()
    return {
        "values": {k: {"value": value(k, store), "locked": KNOBS[k]["locked"]} for k in KNOBS},
        "screens": {
            "saved": store.get("screens", {}),
            # what the configuration says about each screen it names
            "declared": {
                str((o.get("_args") or [""])[0]).lower(): sorted(set(o) & {"mode", "scale", "transform", "position"})
                for o in MANIFEST["outputs"]
            },
        },
        "touchpad": any("Touchpad" in l or "TouchPad" in l for l in open("/proc/bus/input/devices")),
        "updates": MANIFEST["updates"],
        "remapper": bool(MANIFEST["remapper"]),
    }


def change(pairs):
    store = load()
    values = store.setdefault("values", {})
    for key, text in zip(pairs[::2], pairs[1::2]):
        if key not in KNOBS:
            sys.exit(f"no such setting: {key}")
        if KNOBS[key]["locked"]:
            sys.exit(f"frogix.{key} is set in the configuration")
        new = json.loads(text)
        if not fits(key, new):
            sys.exit(f"{key}: {text} does not fit")
        low, high = LIMITS.get(key, (None, None))
        if low is not None and not low <= new <= high:
            sys.exit(f"{key} goes from {low} to {high}")
        if new == KNOBS[key]["value"]:
            values.pop(key, None)
        else:
            values[key] = new
    keys = set(pairs[::2])
    if "look.reduceMotion" in keys or any(k.startswith("input.") for k in keys):
        write_input(store)
    save(store)
    if any(k.startswith("xdg.") for k in keys):
        write_apps(store)
    if any(k.startswith("idle.") for k in keys):
        run("systemctl", "--user", "try-restart", "hypridle.service")


def screen(name, text):
    store = load()
    screens = store.setdefault("screens", {})
    chosen = {k: v for k, v in json.loads(text).items() if k in ("mode", "scale", "transform", "x", "y")}
    if chosen:
        screens[name] = chosen
    else:
        screens.pop(name, None)
    write_screens(store)
    save(store)


def remaps():
    from remap import Remaps  # not needed for anything else

    return Remaps(MANIFEST["remaps"], MANIFEST["remapper"])


def apply():
    store = load()
    if MANIFEST["remapper"]:
        remaps().apply()
    write_input(store)
    write_screens(store)
    write_apps(store)
    # these keep their own state and check for locks themselves
    run("systemctl", "--user", "try-restart", "hypridle.service")
    run("systemctl", "--user", "start", "--no-block", "rice-auto.service")
    for command in (("vitrina-nightlight", "sync"), ("vitrina-walcycle", "sync")):
        run(*command)


def main(args):
    match args:
        case ["dump"]:
            print(json.dumps(dump()))
        case ["lists"]:
            print(json.dumps(lists()))
        case ["get", key]:
            print(json.dumps(value(key, load())))
        case ["set", *pairs] if pairs and len(pairs) % 2 == 0:
            change(pairs)
        case ["screen", name, text]:
            screen(name, text)
        case ["startup", ("add" | "remove") as action, name]:
            startup(action, name)
        case ["launch", name]:
            launch(name)
        case ["remap", *_] if not MANIFEST["remapper"]:
            sys.exit("Input Remapper is not turned on (services.input-remapper.enable)")
        case ["remap", "list"]:
            print(json.dumps(remaps().list()))
        case ["remap", ("add" | "remove" | "use" | "pause" | "resume") as action, *rest]:
            getattr(remaps(), action)(*rest)
        case ["apply"]:
            apply()
        case ["idle"]:
            idle()
        case _:
            sys.exit(__doc__)


main(sys.argv[1:])
