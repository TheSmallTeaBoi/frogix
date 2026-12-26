"""Picks the next wallpaper and remembers which ones you like.

wal-pick                       print one that suits the current light/dark mode
wal-pick favourite|hide PATH   mark a wallpaper, or take the mark off again

A bright picture behind a dark desktop glares and a dark one behind a light
desktop looks like a hole, so brightness has to fit the mode. It is measured
the first time a picture comes up and remembered.
"""

import json
import os
import random
import sys
from pathlib import Path

HOME = Path.home()
RICE = Path(os.environ.get("XDG_CONFIG_HOME") or HOME / ".config") / "rice"
STORE = Path(os.environ.get("XDG_CACHE_HOME") or HOME / ".cache") / "frogix/wallpapers.json"
TYPES = {".jpg", ".jpeg", ".png", ".webp"}
MATCH = os.environ.get("FROGIX_MATCH_MODE", "1") == "1"
LISTS = {"favourite": RICE / "favourites", "hide": RICE / "hidden"}

# mean brightness that suits each mode. they overlap: middling pictures fit both
SUITS = {"dark": (0.0, 0.50), "light": (0.42, 1.0)}
FAVOURITE_CHANCE = 0.35
REMEMBER = 8  # how many recent ones not to repeat
TRIES = 40  # pictures measured before settling for the closest


def lines(path):
    try:
        return [l for l in path.read_text().splitlines() if l]
    except OSError:
        return []


def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text(text)
    tmp.replace(path)


def mark(kind, path):
    here = lines(LISTS[kind])
    here = [l for l in here if l != path] if path in here else here + [path]
    write(LISTS[kind], "".join(l + "\n" for l in here))


def brightness(path):
    from PIL import Image

    with Image.open(path) as im:
        im.draft("L", (64, 64))  # lets JPEG decode small, which is most of the time
        px = im.convert("RGBA").convert("L").resize((32, 32)).tobytes()
    return sum(px) / len(px) / 255


def pick(folder):
    try:
        store = json.loads(STORE.read_text())
    except (OSError, ValueError):
        store = {}
    known, recent = store.get("known", {}), store.get("recent", [])
    mode = "".join(lines(RICE / "mode")).strip()
    low, high = SUITS["light" if mode == "light" else "dark"]

    every = [str(p) for p in Path(folder).rglob("*") if p.suffix.lower() in TYPES and p.is_file()]
    hidden, now = set(lines(LISTS["hide"])), "".join(lines(RICE / "wallpaper")[:1])
    pool = [p for p in every if p not in hidden] or every
    pool = [p for p in pool if p != now] or pool
    pool = [p for p in pool if p not in recent] or pool
    if not pool:
        return None

    random.shuffle(pool)
    liked = set(lines(LISTS["favourite"]))
    if random.random() < FAVOURITE_CHANCE:
        pool.sort(key=lambda p: p not in liked)

    best, miss = pool[0], 9.0
    for path in pool[:TRIES] if MATCH else []:
        try:
            key = f"{path}:{os.stat(path).st_mtime_ns}"
            if key not in known:
                known[key] = round(brightness(path), 3)
        except Exception:
            continue  # unreadable picture: leave it to luck
        off = max(low - known[key], known[key] - high, 0)
        if off < miss:
            best, miss = path, off
        if off == 0:
            break

    write(STORE, json.dumps({"known": known, "recent": ([best] + recent)[:REMEMBER]}))
    return best


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] in LISTS:
        mark(sys.argv[1], sys.argv[2])
    elif len(sys.argv) == 1:
        found = pick(os.environ["FROGIX_WALLPAPERS"])
        if not found:
            sys.exit(1)
        print(found)
    else:
        sys.exit(__doc__)
