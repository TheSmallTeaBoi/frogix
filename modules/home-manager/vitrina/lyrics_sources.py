"""Lyrics from the sources besides lrclib, for Lyrics.js to judge.

Run as `lyrics_sources.py REQUEST`, where REQUEST is JSON from
Lyrics.extraRequest(): {"length": seconds, "queries": [{"title", "artist"}]}.
Prints one JSON array of entries per source that had something, shaped like
lrclib's, with word timing already decoded into "lines". This only narrows the
candidates down by runtime; whether an entry is the right song is decided in
Lyrics.js, for every source alike.

None of these but AMLL is a published API, so each source fails on its own and
silently: a change upstream costs that source, not the lyrics.
"""

import base64
import json
import os
import re
import sys
import time
import unicodedata
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
import zlib
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

# wider than what Lyrics.js accepts, which has the last word
TOLERANCE = 3
TIMEOUT = 8
AGENT = "vitrina/1.0 (frogix quickshell)"
# NetEase and Kugou turn away agents that do not look like a browser
BROWSER = "Mozilla/5.0"
AMLL = "https://raw.githubusercontent.com/amll-dev/amll-ttml-db/main/"
# the public key every KRC reader uses
KRC_KEY = bytes([64, 71, 97, 119, 94, 50, 116, 71, 81, 54, 49, 45, 206, 210, 110, 105])
CREDIT = re.compile(
    r"^\s*(?:[\u4e00-\u9fff /&]{1,12}|(?:OP|SP|Producer|Composer|Lyricist|Written by|Produced by)[^:：]{0,12})\s*[:：]"
)


def get(url, agent=BROWSER, timeout=TIMEOUT):
    request = urllib.request.Request(url, headers={"User-Agent": agent})
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return response.read()


def get_json(url, **kw):
    return json.loads(get(url, **kw))


def query(**kw):
    return urllib.parse.urlencode(kw)


def squash(text):
    text = unicodedata.normalize("NFKD", str(text)).casefold()
    return "".join(c for c in text if c.isalnum())


def near(seconds, length):
    return abs(seconds - length) <= TOLERANCE


def line(start, tokens):
    """One timed line from (seconds, text) tokens, keeping which are followed
    by a space: the others are syllables of the same word."""
    words = []
    for at, text in tokens:
        if not text.strip():
            if words:
                words[-1]["space"] = True
            continue
        if words and text[:1].isspace():
            words[-1]["space"] = True
        words.append({"time": at, "text": text.strip(), "space": text[-1:].isspace()})
    text = "".join(w["text"] + (" " if w["space"] else "") for w in words).strip()
    return {"time": start, "text": text, "words": words}


def entry(ident, title, artist, album, duration, **lyrics):
    return {
        "id": ident,
        "trackName": title,
        "artistName": artist,
        "albumName": album,
        "duration": duration,
        "hasWordSync": "lines" in lyrics,
        **lyrics,
    }


def drop_credits(lines, names):
    """NetEase and Kugou open with "Song - Artist" and who wrote it."""
    lines = [l for l in lines if not CREDIT.match(l["text"]) and "纯音乐" not in l["text"]]
    while lines and " - " in lines[0]["text"] and any(n and n in squash(lines[0]["text"]) for n in names):
        lines = lines[1:]
    return lines


# ------------------------------------------------------------------ netease
def netease_search(request):
    found = {}
    for q in request["queries"]:
        url = "https://music.163.com/api/search/get?" + query(type=1, limit=10, s=f"{q['artist']} {q['title']}")
        for song in (get_json(url).get("result") or {}).get("songs") or []:
            if near(song["duration"] / 1000, request["length"]):
                found[song["id"]] = song
        if found:
            break
    return found


def yrc_lines(text):
    out = []
    for row in text.split("\n"):
        head = re.match(r"\[(\d+),\d+\](.*)", row)
        if head:
            tokens = re.findall(r"\((\d+),\d+,\d+\)(.*?)(?=\(\d+,\d+,\d+\)|$)", head[2])
            out.append(line(int(head[1]) / 1000, [(int(at) / 1000, t) for at, t in tokens]))
    return out


def netease(request, songs):
    out = []
    for ident, song in list(songs.items())[:4]:
        url = "https://music.163.com/api/song/lyric/v1?" + query(id=ident, lv=1, yv=1)
        data = get_json(url)
        artists = [a["name"] for a in song["artists"]]
        names = [squash(n) for n in artists + [song["name"]]]
        lyrics = {}
        words = drop_credits(yrc_lines((data.get("yrc") or {}).get("lyric") or ""), names)
        if words:
            lyrics["lines"] = words
        else:
            rows = ((data.get("lrc") or {}).get("lyric") or "").split("\n")
            rows = [r for r in rows if r.startswith("[") and not CREDIT.match(r.split("]", 1)[-1]) and "纯音乐" not in r]
            if not rows:
                continue
            lyrics["syncedLyrics"] = "\n".join(rows)
        out.append(entry(f"netease:{ident}", song["name"], ", ".join(artists), song["album"]["name"],
                         song["duration"] / 1000, **lyrics))
    return out


# -------------------------------------------------------------------- kugou
def krc_lines(text):
    out = []
    for row in text.split("\n"):
        head = re.match(r"\[(\d+),\d+\](.*)", row.rstrip("\r"))
        if head:
            start = int(head[1])
            tokens = re.findall(r"<(\d+),\d+,\d+>([^<]*)", head[2])
            out.append(line(start / 1000, [((start + int(at)) / 1000, t) for at, t in tokens]))
    return out


def kugou(request):
    length = request["length"]
    candidates = []
    for q in request["queries"]:
        url = "https://krcs.kugou.com/search?" + query(
            ver=1, man="yes", client="mobi", hash="", keyword=f"{q['artist']} {q['title']}",
            duration=round(length * 1000))
        candidates = [c for c in get_json(url).get("candidates") or [] if near(c["duration"] / 1000, length)]
        if candidates:
            break
    out = []
    for c in candidates[:3]:
        url = "https://lyrics.kugou.com/download?" + query(
            ver=1, client="pc", id=c["id"], accesskey=c["accesskey"], fmt="krc", charset="utf8")
        raw = base64.b64decode(get_json(url).get("content") or "")
        if raw[:4] != b"krc1":
            continue
        data = bytes(b ^ KRC_KEY[i % len(KRC_KEY)] for i, b in enumerate(raw[4:]))
        singer = c["singer"].replace("、", ", ")
        names = [squash(n) for n in singer.split(", ") + [c["song"]]]
        lines = drop_credits(krc_lines(zlib.decompress(data).decode("utf-8-sig", "replace")), names)
        if lines:
            out.append(entry(f"kugou:{c['id']}", c["song"], singer, "", c["duration"] / 1000, lines=lines))
    return out


# --------------------------------------------------------------------- ttml
def seconds(stamp):
    total = 0.0
    for part in stamp.removesuffix("s").split(":"):
        total = total * 60 + float(part)
    return total


def local(name):
    return name.rsplit("}", 1)[-1]


def role(element):
    return next((v for k, v in element.attrib.items() if local(k) == "role"), "")


def ttml(text):
    """(lines, body duration) of an Apple-style TTML document. Translations,
    romanisations and backing vocals are left out."""
    if "<!DOCTYPE" in text:
        return [], 0
    lines = []
    duration = 0
    for element in ET.fromstring(text).iter():
        if local(element.tag) == "body" and element.get("dur"):
            duration = seconds(element.get("dur"))
        if local(element.tag) != "p" or not element.get("begin"):
            continue
        spans = [s for s in element if local(s.tag) == "span"]
        sung = [s for s in spans if not role(s) and s.get("begin")]
        if not sung:
            # a line that is only backing vocals is still sung
            sung = [s for b in spans if role(b) == "x-bg" for s in b if s.get("begin") and not role(s)]
        timed = line(seconds(element.get("begin")),
                     [(seconds(s.get("begin")), (s.text or "") + (" " if (s.tail or "")[:1].isspace() else ""))
                      for s in sung])
        if not sung:
            timed["text"] = (element.text or "").strip()
        lines.append(timed)
    return lines, duration


# --------------------------------------------------------------------- amll
def amll_index():
    """The database's song list, about a megabyte, kept for a week."""
    path = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "vitrina" / "amll-index.jsonl"
    if not path.exists() or time.time() - path.stat().st_mtime > 7 * 86400:
        try:
            data = get(AMLL + "metadata/raw-lyrics-index.jsonl", agent=AGENT, timeout=30)
            path.parent.mkdir(parents=True, exist_ok=True)
            part = path.with_suffix(f".{os.getpid()}")
            part.write_bytes(data)
            part.replace(path)
        except OSError:
            if not path.exists():
                raise
    return path.read_text(encoding="utf-8")


def amll(request, songs):
    titles = {squash(q["title"]) for q in request["queries"]} - {""}
    artists = {squash(q["artist"]) for q in request["queries"]} - {""}
    matches = []
    for row in amll_index().splitlines():
        try:
            item = json.loads(row)
            meta = dict(item["metadata"])
        except (ValueError, KeyError):
            continue
        ncm = next((int(i) for i in meta.get("ncmMusicId", []) if i.isdigit() and int(i) in songs), None)
        named = [n for n in meta.get("musicName", []) if squash(n) in titles]
        by_name = named and any(squash(a) in artists for a in meta.get("artists", []))
        if ncm is not None or by_name:
            matches.append((item["rawLyricFile"], meta, ncm, named))
    out = []
    # file names start with when they were submitted: newest first
    for name, meta, ncm, named in sorted(matches, reverse=True)[:3]:
        lines, duration = ttml(get(AMLL + "raw-lyrics/" + urllib.parse.quote(name), agent=AGENT).decode())
        # the body ends with the singing, not the track; NetEase knows better
        if ncm is not None:
            duration = songs[ncm]["duration"] / 1000
        if lines and near(duration, request["length"]):
            out.append(entry(f"amll:{name}", (named or meta.get("musicName") or [""])[0],
                             ", ".join(meta.get("artists", [])), (meta.get("album") or [""])[0],
                             duration, lines=lines))
    return out


# ------------------------------------------------------------- betterlyrics
def betterlyrics(request):
    """Without a key only songs it has already cached are answered. It does
    not say what it matched, so Lyrics.js wants another source to agree."""
    for q in request["queries"]:
        url = "https://lyrics-api.boidu.dev/getLyrics?" + query(s=q["title"], a=q["artist"], d=round(request["length"]))
        try:
            data = get_json(url, agent=AGENT)
        except OSError:
            continue
        lines, duration = ttml(data.get("ttml") or "<tt/>")
        if lines and near(duration, request["length"]):
            return [entry("betterlyrics", q["title"], q["artist"], "", duration, lines=lines, unverified=True)]
    return []


def attempt(source, *args):
    try:
        return source(*args)
    except Exception as error:
        print(f"{source.__name__}: {error}", file=sys.stderr)
        return None


def main():
    request = json.loads(sys.argv[1])
    with ThreadPoolExecutor() as pool:
        jobs = [pool.submit(attempt, kugou, request), pool.submit(attempt, betterlyrics, request)]
        # one search serves NetEase and finds AMLL's files by their NetEase id
        songs = attempt(netease_search, request) or {}
        jobs += [pool.submit(attempt, netease, request, songs), pool.submit(attempt, amll, request, songs)]
        for job in jobs:
            if job.result():
                print(json.dumps(job.result(), ensure_ascii=False))


if __name__ == "__main__":
    main()
