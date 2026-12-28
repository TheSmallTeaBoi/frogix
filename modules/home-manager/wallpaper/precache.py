"""Pre-generates the pywal colour cache for every wallpaper in the folder.

wal-precache          build the cache in the foreground
wal-precache start    build it in the background (systemd user unit, idle priority)
wal-precache stop     stop a running background build
wal-precache status   print JSON with cached/total counts

Progress goes to $XDG_STATE_HOME/frogix/wal-precache.json so the Settings app
can follow along even if you close and reopen it.
"""

from concurrent.futures import ProcessPoolExecutor, as_completed
import json
import logging
import multiprocessing
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

from pywal import colors as wal_colors
from pywal.settings import CACHE_DIR

HOME = Path.home()
STATE = Path(os.environ.get("XDG_STATE_HOME") or HOME / ".local/state") / "frogix"
PROGRESS = STATE / "wal-precache.json"
TYPES = {".jpg", ".jpeg", ".png", ".webp"}
UNIT = "wal-precache"

FOLDER = os.environ.get("FROGIX_WALLPAPERS") or os.environ.get("FROGIX_WALLPAPERS_DIR") or str(HOME / "Pictures/Wallpapers")
DARK_BACKEND = os.environ.get("FROGIX_DARK_BACKEND", "frogix")
LIGHT_BACKEND = os.environ.get("FROGIX_LIGHT_BACKEND", "frogix")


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


def wallpapers():
    root = Path(FOLDER)
    if not root.is_dir():
        return []
    return sorted(
        os.path.abspath(str(p))
        for p in root.rglob("*")
        if p.suffix.lower() in TYPES and p.is_file()
    )


def cache_path(img, backend, light):
    # Match `wal --backend <backend> [-l] -i <img_path>` defaults (sat=None, c16=None)
    return os.path.join(*wal_colors.cache_fname(img, backend, light, CACHE_DIR, None, c16=None))


def is_cached(img):
    return (
        os.path.isfile(cache_path(img, DARK_BACKEND, False))
        and os.path.isfile(cache_path(img, LIGHT_BACKEND, True))
    )


def alive():
    show = ["systemctl", "--user", "show", "-P", "ActiveState", UNIT]
    return subprocess.run(show, capture_output=True, text=True).stdout.strip() in ("active", "activating")


def tell(step, part=-1.0, **more):
    write(PROGRESS, {"running": True, "step": step, "part": part, "at": int(time.time()), **more})


def status():
    job = read(PROGRESS)
    if job.get("running") and time.time() - job.get("at", 0) > 10 and not alive():
        write(
            PROGRESS,
            {
                "running": False,
                "good": False,
                "message": "Stopped before it finished.",
                "at": int(time.time()),
            },
        )
    walls = wallpapers()
    cached = sum(1 for w in walls if is_cached(w))
    return {"cached": cached, "total": len(walls)}


def _build_one(args):
    img, dark_backend, light_backend, cache_dir = args
    logging.getLogger().disabled = True
    generated = False
    for light, backend in ((False, dark_backend), (True, light_backend)):
        cfile = os.path.join(*wal_colors.cache_fname(img, backend, light, cache_dir, None, c16=None))
        if not os.path.isfile(cfile):
            generated = True
        wal_colors.get(img, light=light, backend=backend, cache_dir=cache_dir, sat=None, c16=None, cst=None)
    return generated


def run(quiet=False):
    os.makedirs(os.path.join(CACHE_DIR, "schemes"), exist_ok=True)
    walls = wallpapers()
    total = len(walls)
    if total == 0:
        msg = f"No wallpapers found in {FOLDER}"
        write(PROGRESS, {"running": False, "good": True, "message": msg, "cached": 0, "total": 0, "at": int(time.time())})
        if not quiet:
            print(msg)
        return

    stopped = False

    def handle_stop(_signum, _frame):
        nonlocal stopped
        stopped = True

    signal.signal(signal.SIGTERM, handle_stop)
    signal.signal(signal.SIGINT, handle_stop)

    todo = [w for w in walls if not is_cached(w)]
    already = total - len(todo)
    if not todo:
        msg = f"All {total} wallpapers are already cached"
        write(PROGRESS, {"running": False, "good": True, "message": msg, "cached": total, "total": total, "at": int(time.time())})
        if not quiet:
            print(msg)
        return

    done, failed, told = already, 0, 0.0
    tell("Generating colour cache", done / total, done=done, total=total)
    if not quiet:
        print(f"Pre-generating cache for {len(todo)} of {total} wallpapers ({already} already cached)...", flush=True)

    workers = max(1, min(os.cpu_count() or 2, 4))
    tasks = [(w, DARK_BACKEND, LIGHT_BACKEND, CACHE_DIR) for w in todo]

    try:
        with ProcessPoolExecutor(
            max_workers=workers,
            mp_context=multiprocessing.get_context("fork"),
        ) as pool:
            futures = [pool.submit(_build_one, t) for t in tasks]
            for fut in as_completed(futures):
                if stopped:
                    for pending in futures:
                        pending.cancel()
                    break
                try:
                    fut.result()
                except Exception:
                    failed += 1
                done += 1
                now = time.time()
                if now - told > 0.25 or done == total:
                    told = now
                    tell("Generating colour cache", done / total, done=done, total=total)
                    if not quiet:
                        print(f"\r{done}/{total}", end="", flush=True)
    except Exception as err:
        msg = f"Something went wrong: {err}"
        write(PROGRESS, {"running": False, "good": False, "message": msg, "at": int(time.time())})
        if not quiet:
            print(msg, file=sys.stderr)
        sys.exit(1)

    if not quiet:
        print()

    if stopped:
        cached = sum(1 for w in walls if is_cached(w))
        msg = f"Stopped ({cached} of {total} cached)"
        write(PROGRESS, {"running": False, "good": False, "message": msg, "cached": cached, "total": total, "at": int(time.time())})
        if not quiet:
            print(msg)
        return

    cached = total - failed
    if failed:
        msg = f"Cached {cached} of {total} wallpapers ({failed} could not be read)"
        good = False
    else:
        msg = f"All {total} wallpapers cached"
        good = True

    write(PROGRESS, {"running": False, "good": good, "message": msg, "cached": cached, "total": total, "at": int(time.time())})
    if not quiet:
        print(msg)


def start():
    if alive():
        return
    tell("Starting")
    keep = [
        f"--setenv={k}={v}"
        for k, v in os.environ.items()
        if k.startswith("FROGIX_") or k in ("PATH", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_CONFIG_HOME")
    ]
    subprocess.run(
        [
            "systemd-run",
            "--user",
            "--collect",
            "--quiet",
            f"--unit={UNIT}",
            "--property=Nice=19",
            "--property=CPUWeight=idle",
            "--property=IOSchedulingClass=idle",
            *keep,
            sys.executable,
            __file__,
            "run",
            "--quiet",
        ]
    )


def stop():
    subprocess.run(["systemctl", "--user", "stop", UNIT], capture_output=True)
    walls = wallpapers()
    cached = sum(1 for w in walls if is_cached(w))
    write(
        PROGRESS,
        {
            "running": False,
            "good": False,
            "message": f"Stopped ({cached} of {len(walls)} cached)",
            "cached": cached,
            "total": len(walls),
            "at": int(time.time()),
        },
    )


if __name__ == "__main__":
    match sys.argv[1:]:
        case [] | ["run"]:
            run(quiet=False)
        case ["run", "--quiet"]:
            run(quiet=True)
        case ["start"]:
            start()
        case ["stop"]:
            stop()
        case ["status"]:
            print(json.dumps(status()))
        case _:
            sys.exit(__doc__)
