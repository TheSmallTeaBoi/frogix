"""The Updates page of the Settings app.

frogix-upgrade check             look for updates, print what is new
frogix-upgrade status            what is known without the network
frogix-upgrade start KIND [N]    run it in the background
frogix-upgrade run KIND [N]      frogix, packages, rebuild, or restore N

Progress goes to $XDG_STATE_HOME/frogix/upgrade.json. Everything happens as
the user; only the last step, switching to the finished system, asks for the
password (frogix-activate in system/updater.nix).
"""

import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

HOME = Path.home()
STATE = Path(os.environ.get("XDG_STATE_HOME") or HOME / ".local/state") / "frogix"
PROGRESS, CHECKED, LOG = STATE / "upgrade.json", STATE / "upgrade-check.json", STATE / "upgrade.log"
REPO = Path(os.environ["FROGIX_REPO"])
URL, BRANCH = os.environ["FROGIX_URL"], os.environ["FROGIX_BRANCH"]
ACTIVATE, HOST = os.environ["FROGIX_ACTIVATE"], os.environ["FROGIX_HOST"]
PACKAGES = os.environ.get("FROGIX_PACKAGES") == "1"
NEXT = STATE / "next"  # keeps the finished build from being cleaned up
UPSTREAM = "refs/frogix/upstream"
PROFILES = Path("/nix/var/nix/profiles")


def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text(json.dumps(data))
    tmp.replace(path)


def read(path):
    try:
        return json.loads(path.read_text())
    except (OSError, ValueError):
        return {}


def git(*args, timeout=20):
    env = dict(os.environ, GIT_TERMINAL_PROMPT="0")
    return subprocess.run(["git", "-C", str(REPO), *args], capture_output=True, text=True, timeout=timeout, env=env)


# ----------------------------------------------------------------- looking
def entries(text):
    """The changelog as [heading, body] pairs."""
    parts = re.split(r"^## (.+)$", text, flags=re.M)
    return list(zip(parts[1::2], (p.strip() for p in parts[2::2])))


def packages_from():
    lock = read(REPO / "flake.lock")
    nodes = lock.get("nodes", {})
    name = nodes.get(lock.get("root"), {}).get("inputs", {}).get("nixpkgs")
    return nodes.get(name, {}).get("locked", {}).get("lastModified", 0) if isinstance(name, str) else 0


def versions():
    now = os.path.realpath("/run/current-system")
    found = []
    for link in PROFILES.glob("system-*-link"):
        number = re.fullmatch(r"system-(\d+)-link", link.name)
        if number and link.exists():
            found.append((int(number[1]), int(link.lstat().st_mtime), os.path.realpath(link)))
    found.sort(reverse=True)
    result, seen = [], set()
    for number, made, path in found:
        if path not in seen:  # the same system again is not another choice
            seen.add(path)
            result.append({"number": number, "made": made, "current": path == now})
    return result[:8]


def needs_restart():
    booted, now = Path("/run/booted-system"), Path("/run/current-system")
    try:
        return any(os.path.realpath(booted / p) != os.path.realpath(now / p) for p in ("kernel", "initrd", "kernel-modules"))
    except OSError:
        return False


def alive():
    show = ["systemctl", "--user", "show", "-P", "ActiveState", "frogix-upgrade"]
    return subprocess.run(show, capture_output=True, text=True).stdout.strip() in ("active", "activating")


def status():
    job = read(PROGRESS)
    if job.get("running") and time.time() - job.get("at", 0) > 10 and not alive():
        write(PROGRESS, {"running": False, "good": False, "message": "It stopped before it was done. Nothing has changed.", "at": int(time.time())})
    seen = read(CHECKED)
    return {
        "repo": str(REPO),
        "found": (REPO / "flake.nix").exists(),
        "checked": seen.get("checked", 0),
        "news": seen.get("news", []),
        "behind": seen.get("behind", 0),
        "error": seen.get("error", ""),
        "packages": packages_from(),
        "canPackages": PACKAGES,
        "versions": versions(),
        "restart": needs_restart(),
    }


def check():
    seen = {"checked": int(time.time()), "news": [], "behind": 0, "error": ""}
    try:
        if git("rev-parse", "HEAD").returncode:
            seen["error"] = f"{REPO} is not a git repository"
        elif git("fetch", "--no-tags", URL, f"+refs/heads/{BRANCH}:{UPSTREAM}", timeout=60).returncode:
            seen["error"] = "Could not look for updates. Is the network working?"
        else:
            seen["behind"] = int(git("rev-list", "--count", f"HEAD..{UPSTREAM}").stdout or 0)
            if seen["behind"]:
                old = {h for h, _ in entries(git("show", "HEAD:CHANGELOG.md").stdout)}
                new = entries(git("show", f"{UPSTREAM}:CHANGELOG.md").stdout)
                seen["news"] = [{"title": h, "text": b} for h, b in new if h not in old][:10]
    except subprocess.TimeoutExpired:
        seen["error"] = "Could not look for updates. Is the network working?"
    write(CHECKED, seen)


# ----------------------------------------------------------------- doing
class Stop(Exception):
    pass


def tell(step, part=-1.0, **more):
    write(PROGRESS, {"running": True, "step": step, "part": part, "at": int(time.time()), **more})


def logged(command):
    done = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    with LOG.open("a") as log:
        log.write(done.stdout)
    return done


def last_words(text):
    lines = [l.strip() for l in text.splitlines() if l.strip()]
    return "\n".join(lines[-6:])


def build():
    """Builds the system and reports how far along it is."""
    tell("Preparing")
    command = ["nix", "build", "--out-link", str(NEXT), "--print-out-paths", "--log-format", "internal-json", "-v"]
    command += ["--extra-experimental-features", "nix-command flakes"]
    command.append(f'{REPO}#nixosConfigurations."{HOST}".config.system.build.toplevel')
    work = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    kinds, counts, problems, told = {}, {}, [], 0.0
    with LOG.open("a") as log:
        for line in work.stderr:
            try:
                event = json.loads(line.removeprefix("@nix "))
            except ValueError:
                log.write(line)
                continue
            action, number = event.get("action"), event.get("id")
            if action == "msg":
                text = re.sub(r"\x1b\[[0-9;]*m", "", event.get("msg", ""))
                log.write(text + "\n")
                if event.get("level") == 0:
                    problems.append(event.get("raw_msg") or text)
            elif action == "start":
                kinds[number] = event.get("type")
            elif action == "result" and event.get("type") == 101:  # a line of build output
                log.write(str(event["fields"][0]) + "\n")
            elif action == "result" and event.get("type") == 105 and kinds.get(number) in (103, 104):
                # 103 downloads, 104 builds
                counts[number] = event["fields"][:2]
                done, total = (sum(c[i] for c in counts.values()) for i in (0, 1))
                # one or two is mostly fetching sources, which can take long
                # without anything to count
                if total > 2 and time.time() - told > 0.3:
                    told = time.time()
                    tell("Getting everything ready", done / total, done=done, total=total)
    out = work.stdout.read().strip()
    if work.wait() or not out:
        raise Stop("The new version could not be built, so your system stays as it is.\n" + last_words("\n".join(problems[-2:])))
    return out.splitlines()[-1]


def activate(path, kind):
    if os.path.realpath(path) == os.path.realpath("/run/current-system"):
        return "This is already the version you are using"
    tell("Waiting for your password")
    done = logged(["/run/wrappers/bin/pkexec", ACTIVATE, path])
    if done.returncode in (126, 127):
        raise Stop("Cancelled. " + ("The update is downloaded, Apply on the Configuration page installs it." if kind == "frogix" else "Nothing has changed."))
    if done.returncode:
        raise Stop("The new version is in place, but not everything started.\n" + last_words(done.stdout))
    said = {"restore": "You are back on the version you picked", "rebuild": "Your configuration is in use"}.get(kind, "Everything is up to date")
    return said + (". Restart to finish." if needs_restart() else "")


def act(kind, number):
    if kind == "restore":
        return activate(os.path.realpath(PROFILES / f"system-{int(number)}-link"), kind)
    if kind == "frogix":
        tell("Getting the update")
        done = logged(["frogix-update", str(REPO)])
        if done.returncode:
            raise Stop(last_words(done.stdout))
    lock, before = REPO / "flake.lock", None
    if kind == "packages":
        tell("Looking for new packages")
        before = lock.read_text()
        done = logged(["nix", "--extra-experimental-features", "nix-command flakes", "flake", "update", "--flake", str(REPO)])
        if done.returncode:
            raise Stop("Could not look for new packages.\n" + last_words(done.stdout))
    try:
        path = build()
    except Stop:
        if before is not None:
            lock.write_text(before)
        raise
    return activate(path, kind)


def work(kind, number=None):
    STATE.mkdir(parents=True, exist_ok=True)
    LOG.write_text("")
    try:
        said, good = act(kind, number), True
    except Stop as stop:
        said, good = str(stop), False
    except Exception as error:
        said, good = f"Something went wrong: {error}", False
    NEXT.unlink(missing_ok=True)
    if good and kind == "frogix":
        write(CHECKED, dict(read(CHECKED), news=[], behind=0))
    write(PROGRESS, {"running": False, "good": good, "message": said, "at": int(time.time())})
    announce(good, said)


def announce(good, said):
    """Switching can restart the desktop and close Settings with it, so the
    result is said once more when there is something to say it."""
    title = "Settings finished" if good else "Settings could not finish"
    time.sleep(4)
    for _ in range(10):
        if subprocess.run(["notify-send", "-a", "Settings", title, said], capture_output=True).returncode == 0:
            return
        time.sleep(2)


def start(args):
    if alive():
        return
    tell("Starting")
    # a unit of its own: installing an update can restart the shell
    keep = [f"--setenv={k}={v}" for k, v in os.environ.items() if k.startswith("FROGIX_") or k in ("PATH", "XDG_STATE_HOME")]
    subprocess.run(
        ["systemd-run", "--user", "--collect", "--quiet", "--unit=frogix-upgrade", *keep, sys.executable, __file__, "run", *args]
    )


match sys.argv[1:]:
    case ["check"]:
        check()
        print(json.dumps(status()))
    case ["status"]:
        print(json.dumps(status()))
    case ["start", ("frogix" | "packages" | "rebuild") as kind]:
        start([kind])
    case ["start", "restore", number]:
        start(["restore", number])
    case ["run", kind, *rest]:
        work(kind, *rest)
    case _:
        sys.exit(__doc__)
