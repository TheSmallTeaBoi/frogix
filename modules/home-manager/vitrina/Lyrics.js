.pragma library

/* Lyrics matching. Pure functions with no shell state: shell.qml calls urls()
   to know what to fetch from lrclib.net, extraRequest() for what to hand
   lyrics_sources.py about the other sources, and pick() to choose from the
   combined results.

   lrclib is crowd-sourced: one song commonly has twenty entries covering the
   album cut, sped-up versions and remixes, and some carry a duration that
   contradicts their own timestamps. So title and artist decide whether an
   entry is the right song, and runtime decides whether its timestamps can be
   trusted for the recording that is playing.

   Word timing is preferred, but it comes from a different field (lyricsfile,
   YAML) and a wrong one is far more noticeable than a wrong line, so it has
   to pass stricter checks than line timing does. */

/* lrclib's own exact lookup allows 2s; web players round theirs, so one more */
const SYNC_TOLERANCE = 3
/* word timing is only shown when the runtime agrees this closely */
const WORD_TOLERANCE = 2
/* a silence longer than this blanks the line instead of leaving it up */
const LONG_GAP = 12
const MIN_LENGTH = 30
const MAX_LENGTH = 1200

const DECORATION = /\b(official|lyrics?|audio|video|visuali[sz]er|hd|hq|hdr|4k|8k|mv|m\/v|explicit|clean|remaster(ed)?|colou?r coded|sub(title)?s?|feat|ft|featuring|prod|with)\b/i
const VERSION_SUFFIX = /\b(remaster(ed)?|version|edit|mix|remix|live|mono|stereo|single|acoustic|demo|bonus|instrumental|sped up|slowed|official|lyrics?|video|audio|visuali[sz]er)\b/i
const BRACKETS = /[(\[\u3010][^)\]\u3011]*[)\]\u3011]/g

function norm(s) {
    return String(s || "")
        .normalize("NFKD")
        .replace(/[\u0300-\u036f]/g, "")
        .toLowerCase()
        .replace(/[\u2018\u2019\u02bc'`]/g, "")
        .replace(/&/g, " and ")
        .replace(/[\u0021-\u002f\u003a-\u0040\u005b-\u0060\u007b-\u00bf\u2010-\u205e\u3000-\u3020\uff5c]/g, " ")
        .replace(/\s+/g, " ")
        .trim()
}

function squash(s) {
    return norm(s).replace(/ /g, "")
}

/* drop "(Official Video)" and "(feat. X)" but keep "(Live)" or "(Part 2)" */
function cleanTitle(raw) {
    return String(raw || "")
        .replace(BRACKETS, all => DECORATION.test(all) && versionTags(all).length === 0 ? " " : all)
        .replace(/\s+/g, " ")
        .trim()
}

function cleanArtist(raw) {
    return String(raw || "")
        .replace(/\s*[-\u2013\u2014]\s*topic\s*$/i, "")
        .replace(/\s*vevo\s*$/i, "")
        .replace(/\s*[-\u2013\u2014]?\s*\bofficial(\s+(channel|music))?\s*$/i, "")
        .trim()
}

/* the bare song name: no brackets, version suffix or credits. Falls back to
   the full title for songs that are nothing but a bracket. */
function coreTitle(raw) {
    let t = String(raw || "").replace(BRACKETS, " ")
    const parts = t.split(/\s+[-\u2013\u2014]\s+/)
    while (parts.length > 1 && VERSION_SUFFIX.test(parts[parts.length - 1]))
        parts.pop()
    t = parts.join(" - ").replace(/\s(feat|ft|featuring|prod)\b.*$/i, "")
    return norm(t) || norm(raw)
}

/* which non-album recording a title names. Only brackets and dash/pipe
   suffixes count, so "Live Forever" is not a live version. */
function versionTags(raw) {
    const s = String(raw || "")
    const inner = (s.match(BRACKETS) || []).join(" ")
    const suffix = s.replace(BRACKETS, " ").split(/\s+[-\u2013\u2014]\s+|\s*[|\uff5c]\s*/).slice(1).join(" | ")
    const both = inner + " | " + suffix
    const tags = []
    if (/\blive\b/i.test(inner) || /\blive\s+(at|from|in|on|version|session|performance)\b|\|\s*live\s*(\||$)/i.test(both))
        tags.push("live")
    if (/\b(remix|bootleg|mashup)\b/i.test(both))
        tags.push("remix")
    if (/\bacoustic\b/i.test(both))
        tags.push("acoustic")
    if (/\b(instrumental|karaoke|off vocal)\b/i.test(both))
        tags.push("instrumental")
    if (/\b(sped[ -]?up|speed up|nightcore)\b/i.test(both))
        tags.push("fast")
    if (/\bslowed\b/i.test(both))
        tags.push("slow")
    if (/\bdemo\b/i.test(both))
        tags.push("demo")
    if (/\bcover\b/i.test(both))
        tags.push("cover")
    return tags
}

/* every way the metadata can be read as song + artist, best first. Web
   players report the upload channel as the artist and put "Artist - Song" in
   the title, so each part is tried as the song with the rest as evidence for
   the artist. A reading without any artist evidence is never produced: a bare
   title match is how unrelated songs used to slip in. */
function readings(track) {
    const artist = cleanArtist(track.artist)
    const pipes = cleanTitle(track.title).split(/\s*[|\uff5c]\s*/).filter(p => p.length > 0)
    if (pipes.length === 0)
        return []
    const base = pipes[0]
    const rest = pipes.slice(1)
    const out = []
    const seen = []
    const add = (title, artists) => {
        const names = artists.filter(a => norm(a).length > 0)
        const core = coreTitle(title)
        const key = core + "\n" + names.join("\n")
        if (core.length === 0 || names.length === 0 || seen.indexOf(key) >= 0)
            return
        seen.push(key)
        out.push({ title: title, core: core, artists: names })
    }
    const parts = base.split(/\s+[-\u2013\u2014]\s+/).filter(p => p.length > 0)
    const known = artist.length > 0 && parts.some(p => squash(p) === squash(artist))
    if (parts.length > 1) {
        /* a player with real tags has the performer in the artist field and
           only a version after the dash ("Song - Remastered 2011") */
        if (!known && VERSION_SUFFIX.test(parts[parts.length - 1]))
            add(base, [artist].concat(rest))
        add(parts.slice(1).join(" - "), [parts[0], artist].concat(rest))
        for (let i = 0; i < parts.length; i++)
            add(parts[i], parts.filter((p, j) => j !== i).concat([artist], rest))
    }
    add(base, [artist].concat(rest))
    const by = base.match(/^(.+?)\s+by\s+(.+)$/i)
    if (by)
        add(by[1], [by[2], artist])
    const quoted = base.match(/^(.*?)["\u201c\u300c\u300e]([^"\u201d\u300d\u300f]+)["\u201d\u300d\u300f](.*)$/)
    if (quoted)
        add(quoted[2], [quoted[1], quoted[3], artist])
    return out
}

function validLength(sec) {
    return sec >= MIN_LENGTH && sec <= MAX_LENGTH
}

/* everything worth asking lrclib for this track, fetched as one batch so the
   best entry is chosen across all answers rather than from the first hit */
function urls(track) {
    const len = Number(track.length) || 0
    if (len > 0 && !validLength(len))
        return []
    if (versionTags(track.title).indexOf("instrumental") >= 0)
        return []
    const api = "https://lrclib.net/api/"
    const enc = encodeURIComponent
    const rs = readings(track).slice(0, 2)
    const out = []
    const add = u => {
        if (out.indexOf(u) < 0)
            out.push(u)
    }
    for (const r of rs) {
        const named = "track_name=" + enc(r.core) + "&artist_name=" + enc(norm(r.artists[0]))
        if (len > 0)
            add(api + "get?" + named + "&duration=" + Math.round(len))
        add(api + "search?" + named)
    }
    if (rs.length > 0) {
        add(api + "search?q=" + enc(norm(rs[0].artists[0]) + " " + rs[0].core))
        /* the uploader may not be the performer; without their name the
           search still finds the song and pick() verifies the artist */
        add(api + "search?q=" + enc(norm(cleanTitle(track.title).split(/[|\uff5c]/)[0])))
    }
    return out
}

/* what lyrics_sources.py searches for, or "" when it should not be asked:
   without a runtime nothing it found could be trusted */
function extraRequest(track) {
    const len = Number(track.length) || 0
    const rs = readings(track)
    if (len <= 0 || urls(track).length === 0 || rs.length === 0)
        return ""
    const queries = []
    const add = (title, artist) => {
        if (!queries.some(q => norm(q.title) === norm(title) && norm(q.artist) === norm(artist)))
            queries.push({ title: title, artist: artist })
    }
    for (const r of rs.slice(0, 2))
        add(r.title, r.artists[0])
    return JSON.stringify({ length: len, queries: queries })
}

function editDistance(a, b) {
    let prev = []
    for (let j = 0; j <= b.length; j++)
        prev.push(j)
    for (let i = 1; i <= a.length; i++) {
        const row = [i]
        for (let j = 1; j <= b.length; j++)
            row.push(Math.min(prev[j] + 1, row[j - 1] + 1, prev[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1)))
        prev = row
    }
    return prev[b.length]
}

/* 2 same, 1 a typo apart, 0 different */
function titleMatch(a, b) {
    const x = a.replace(/ /g, "")
    const y = b.replace(/ /g, "")
    if (x === y)
        return 2
    const longest = Math.max(x.length, y.length)
    /* "Part 1" and "Part 2" are one edit apart but not a typo */
    if (longest < 8 || x.replace(/\D/g, "") !== y.replace(/\D/g, ""))
        return 0
    return editDistance(x, y) / longest <= 0.12 ? 1 : 0
}

function names(s) {
    return String(s || "")
        .split(/\s*(?:[,;&\/+\u00d7]|\b(?:and|feat|ft|featuring|with|x|y|vs)\b\.?)\s*/i)
        .concat([String(s || "")])
        .map(squash)
        .filter(n => n.length > 0)
}

/* 2 a credited name is the same, 1 it only appears inside the evidence, 0 no */
function artistMatch(evidence, candidate) {
    const theirs = names(candidate)
    let best = 0
    for (const e of evidence) {
        const ours = names(e)
        if (theirs.some(n => ours.indexOf(n) >= 0))
            return 2
        const words = " " + norm(e) + " "
        const packed = squash(e)
        const whole = norm(candidate)
        if ((whole.length >= 3 && words.indexOf(" " + whole + " ") >= 0) || theirs.some(n => n.length >= 5 && packed.indexOf(n) >= 0))
            best = 1
    }
    return best
}

/* a YAML scalar as lrclib's writers emit it: plain, 'single' or "double"
   quoted, already unfolded onto one line */
function scalar(raw) {
    const s = raw.trim()
    if (s[0] === "'")
        return s.slice(1, -1).replace(/''/g, "'")
    if (s[0] !== '"')
        return s
    const named = { n: "\n", t: "\t", r: "\r", "0": "\0" }
    return s.slice(1, -1).replace(/\\(x[0-9a-fA-F]{2}|u[0-9a-fA-F]{4}|U[0-9a-fA-F]{8}|.)/g, (all, c) =>
        c.length > 1 ? String.fromCodePoint(parseInt(c.slice(1), 16)) : (named[c] || c))
}

/* the lines: section of a Lyricsfile as [{ text, start_ms, words: [...] }].
   Not a YAML parser: it reads the two levels of lists the format has. */
function lyricsfileLines(doc) {
    const out = []
    let inside = false
    let level = -1
    let line = null
    let item = null
    let key = ""
    let column = 0
    let value = ""
    const flush = () => {
        if (item && key.length > 0)
            item[key] = key === "text" ? scalar(value) : Number(value)
        key = ""
    }
    for (const row of String(doc || "").split(/\r?\n/)) {
        if (!inside) {
            inside = /^lines:\s*$/.test(row)
            continue
        }
        const m = row.match(/^( *)(- )?([a-z_]+):(?: (.*))?$/)
        const indent = row.length - row.replace(/^ +/, "").length
        /* deeper than the key, or blank: the rest of a folded string */
        if (key === "text" && (row.trim().length === 0 || indent > column)) {
            if (value.endsWith("\\") && value[0] === '"')
                value = value.slice(0, -1) + row.trim()
            else
                value += " " + row.trim()
            continue
        }
        if (!m) {
            if (row.length > 0 && indent === 0)
                break
            continue
        }
        if (indent === 0 && !m[2])
            break
        flush()
        if (m[2]) {
            if (level < 0)
                level = indent
            if (indent === level) {
                line = { words: [] }
                out.push(line)
                item = line
            } else if (line) {
                item = {}
                line.words.push(item)
            }
        } else if (line && indent === level + 2) {
            item = line
        }
        column = indent + (m[2] ? 2 : 0)
        if (m[3] === "text" || m[3] === "start_ms") {
            key = m[3]
            value = m[4] || ""
        }
    }
    flush()
    return out
}

/* word timing from evenly slicing each line is generated, not listened to */
function isEven(words) {
    const step = words[1].time - words[0].time
    return words.every((w, i) => i === 0 || Math.abs(w.time - words[i - 1].time - step) < 0.011)
}

/* lines like parse() returns, from an entry's lyricsfile, or null unless its
   word timing holds together. A line whose words do not spell the line, run
   backwards or fall outside the track loses them and lights as a whole. */
function parseWords(entry, len) {
    const doc = String(entry.lyricsfile || "")
    /* no [offset:] equivalent has been seen; do not guess its direction */
    if (!entry.hasWordSync || /^ +offset_ms: *-?[1-9]/m.test(doc))
        return null
    /* other sources arrive decoded, lrclib's as a YAML document */
    const source = entry.lines || lyricsfileLines(doc).map(l => ({
        time: l.start_ms / 1000,
        text: l.text,
        words: l.words.map(w => ({ time: w.start_ms / 1000, text: String(w.text || "").trim(), space: /\s$/.test(w.text) }))
    }))
    const out = []
    let sung = 0
    let worded = 0
    let long = 0
    let even = 0
    for (const l of source) {
        const text = String(l.text || "").replace(/\s+/g, " ").trim()
        const time = l.time
        if (!(time >= 0))
            return null
        let words = l.words.filter(w => w.text.length > 0)
        const spelled = words.map(w => w.text).join("").replace(/\s/g, "") === text.replace(/\s/g, "")
        const ordered = words.every((w, i) => w.time >= (i > 0 ? words[i - 1].time : time - 1) && w.time <= len + 1)
        const stacked = words.length > 2 && words[0].time === words[words.length - 1].time
        if (!spelled || !ordered || stacked)
            words = []
        if (text.length > 0) {
            sung++
            if (words.length > 0)
                worded++
            if (words.length > 3) {
                long++
                if (isEven(words))
                    even++
            }
        }
        out.push({ time: time, text: text, words: words })
    }
    if (sung < 2 || worded < sung * 0.8 || even > long / 2)
        return null
    return out.sort((a, b) => a.time - b.time)
}

/* share of a's lines that start within 2s of one of b's */
function agreement(a, b) {
    const hits = a.filter(t => b.some(u => Math.abs(t - u) <= 2))
    return a.length > 0 ? hits.length / a.length : 0
}

function median(list) {
    const s = list.slice().sort((a, b) => a - b)
    return s[Math.floor(s.length / 2)]
}

/* one JSON document per line, as curl prints the batch from urls(). answered
   is false when nothing came back at all, i.e. the network failed. */
function parseResponses(text) {
    const entries = []
    const seen = {}
    let answered = false
    for (const row of String(text || "").split("\n")) {
        let data
        try {
            data = JSON.parse(row)
        } catch (e) {
            continue
        }
        answered = true
        for (const r of Array.isArray(data) ? data : [data]) {
            if (r && r.id && !seen[r.id]) {
                seen[r.id] = true
                entries.push(r)
            }
        }
    }
    return { entries: entries, answered: answered }
}

/* whether an entry that does not say what song it is has the words of one
   that does */
function corroborated(entry, known) {
    const sung = (entry.lines || []).map(l => squash(l.text)).filter(t => t.length > 0)
    return sung.length > 0 && known.length > 0 && sung.filter(t => known.indexOf(t) >= 0).length >= sung.length * 0.6
}

function untimed(lines) {
    return lines.map(l => ({ time: l.time, text: l.text, words: [] }))
}

/* { synced, worded, lines: [{ time, text, words }] }, or null when nothing is the same song.
   synced is false when the song is right but no entry fits this recording. */
function pick(track, entries) {
    const len = Number(track.length) || 0
    const rs = readings(track)
    const tags = versionTags(track.title).join()
    const album = norm(track.album)
    const timed = []
    let loose = null
    /* all the text known to be this song's, for corroborated() */
    let known = ""
    const ordered = entries.filter(e => !e.unverified).concat(entries.filter(e => e.unverified))
    for (const e of ordered) {
        const core = coreTitle(e.trackName)
        let title = 0
        let artist = 0
        let exact = false
        for (const r of rs) {
            const t = titleMatch(r.core, core)
            const a = t > 0 ? artistMatch(r.artists, e.artistName) : 0
            if (a > 0 && t + a > title + artist) {
                title = t
                artist = a
                exact = norm(r.title) === norm(cleanTitle(e.trackName))
            }
        }
        if (title === 0 || artist === 0 || (e.unverified && !corroborated(e, known)))
            continue
        if (!e.unverified && title === 2 && artist === 2)
            known += squash(e.plainLyrics || String(e.syncedLyrics || "").replace(/\[[^\]]*\]/g, "") || (e.lines || []).map(l => l.text).join(""))
        const off = len > 0 && e.duration > 0 ? Math.abs(len - e.duration) : Infinity
        const fits = off <= SYNC_TOLERANCE && versionTags(e.trackName).join() === tags
        const worded = fits && off <= WORD_TOLERANCE && title === 2 && artist === 2 ? parseWords(e, len) : null
        const lines = worded || (e.lines ? untimed(e.lines) : parse(e.syncedLyrics))
        const sung = lines.filter(l => l.text.length > 0)
        const score = (exact ? 0 : 2) + (2 - title) * 2 + (2 - artist) * 2 + (album.length > 0 && norm(e.albumName) !== album ? 1 : 0)
        /* lines past the end of the track mean the entry was timed to another
           recording, whatever duration it claims */
        if (fits && sung.length > 1 && sung[sung.length - 1].time <= len + 1) {
            timed.push({ score: score + off, lines: lines, worded: worded !== null, starts: sung.map(l => l.time), first: sung[0].time, last: sung[sung.length - 1].time })
            continue
        }
        /* nothing vouches for the recording here, so be strict on the names */
        if (title < 2 || artist < 2)
            continue
        const plain = sung.length > 0 ? sung : String(e.plainLyrics || "").split("\n").map(t => ({ time: 0, text: t.trim() })).filter(l => l.text.length > 0)
        const looseScore = score + Math.min(off, 600) / 10
        if (plain.length > 0 && (loose === null || looseScore < loose.score))
            loose = { score: looseScore, lines: plain }
    }
    if (timed.length > 0) {
        /* entries for one recording agree on when singing starts and ends; a
           badly timed one stands out from the rest */
        const first = median(timed.map(t => t.first))
        const last = median(timed.map(t => t.last))
        for (const t of timed)
            t.score += Math.min(6, Math.abs(t.first - first)) + Math.min(6, Math.abs(t.last - last) / 2)
        timed.sort((a, b) => a.score - b.score)
        /* a word-timed entry also has to agree line by line with the typical
           other entry, or it was timed to another edit of the same length */
        const best = timed.find(t => t.worded && (timed.length < 3 || median(timed.filter(u => u !== t).map(u => agreement(t.starts, u.starts))) >= 0.5))
        if (best)
            return { synced: true, worded: true, lines: withGaps(best.lines) }
        /* word timing that was not trusted is not shown */
        return { synced: true, worded: false, lines: withGaps(untimed(timed[0].lines)) }
    }
    return loose ? { synced: false, worded: false, lines: loose.lines } : null
}

/* LRC to sorted { time, text }. A row may carry several leading [mm:ss.xx]
   stamps and enhanced-LRC <mm:ss.xx> word tags; empty text marks a silence. */
function parse(raw) {
    const out = []
    const text = String(raw || "")
    const shift = text.match(/^\s*\[offset:\s*([+-]?\d+)\s*\]/im)
    /* a positive [offset:] in milliseconds makes lines appear sooner */
    const offset = shift ? parseInt(shift[1]) / 1000 : 0
    for (const row of text.split("\n")) {
        const head = row.match(/^\s*((?:\[\d+:\d+(?:[.:]\d+)?\]\s*)+)(.*)$/)
        if (!head)
            continue
        const plain = head[2].replace(/<\d+:\d+(?:\.\d+)?>/g, "").replace(/\s+/g, " ").trim()
        const line = /^[\u266a\u266b\u266c\s.]*$/.test(plain) ? "" : plain
        /* enhanced LRC: a <mm:ss.xx> tag before each word. Keep them so
           the view can light words up as they are sung; a line without
           tags has words: [] and only ever lights as a whole. Each tag
           times the word that follows it. Word tags are a bonus, never a
           reason to drop the line: if this throws, fall back to []. */
        let words = []
        try {
            const re = /<(\d+):(\d+)(?:\.(\d+))?>/g
            const tags = []
            let m
            while ((m = re.exec(head[2])) !== null)
                tags.push({ index: m.index, match: m[0], mm: m[1], ss: m[2], frac: m[3] })
            for (let i = 0; i < tags.length; i++) {
                const end = i + 1 < tags.length ? tags[i + 1].index : head[2].length
                const w = head[2].slice(tags[i].index + tags[i].match.length, end).trim()
                if (w.length > 0)
                    words.push({ time: Math.max(0, parseInt(tags[i].mm) * 60 + parseFloat(tags[i].ss + "." + (tags[i].frac || "0")) - offset), text: w, space: true })
            }
        } catch (e) {
            words = []
        }
        const stamps = head[1].match(/\d+:\d+(?:[.:]\d+)?/g)
        const stampTime = s => {
            const sm = s.match(/^(\d+):(\d+)(?:[.:](\d+))?$/)
            return Math.max(0, parseInt(sm[1]) * 60 + parseFloat(sm[2] + "." + (sm[3] || "0")) - offset)
        }
        for (const stamp of stamps) {
            const lineTime = stampTime(stamp)
            /* a repeated stamp re-sings the same words, so their tags shift
               by the same delta from the first stamp rather than staying put */
            const delta = lineTime - stampTime(stamps[0])
            out.push({ time: lineTime, text: line,
                       words: words.map(w => ({ time: Math.max(0, w.time + delta), text: w.text, space: w.space })) })
        }
    }
    out.sort((a, b) => a.time - b.time)
    return out
}

/* keep only silences long enough to notice, and add the ones the entry left
   out, so a line does not sit there through a solo or the outro */
function withGaps(lines) {
    const out = []
    for (let i = 0; i < lines.length; i++) {
        const l = lines[i]
        const next = i + 1 < lines.length ? lines[i + 1].time : Infinity
        if (l.text.length === 0) {
            if (next - l.time >= 3 && (out.length === 0 || out[out.length - 1].text.length > 0))
                out.push(l)
            continue
        }
        out.push(l)
        if (next - l.time > LONG_GAP) {
            /* never blank a line while its words are still being sung */
            const sungUntil = l.words && l.words.length > 0 ? l.words[l.words.length - 1].time + 3 : 0
            out.push({ time: Math.max(sungUntil, l.time + Math.min(LONG_GAP - 3, Math.max(5, l.text.length * 0.12))), text: "" })
        }
    }
    return out
}

function indexAt(lines, pos) {
    let idx = -1
    for (let i = 0; i < lines.length && lines[i].time <= pos; i++)
        idx = i
    return idx
}

/* the start of a line's text up to the last word sung at pos, or null when
   the line has no word timing */
function sungText(line, pos) {
    if (!line || !line.words || line.words.length === 0)
        return null
    const lit = wordIndexAt(line, pos)
    let end = 0
    for (let i = 0; i <= lit; i++) {
        const at = line.text.indexOf(line.words[i].text, end)
        if (at >= 0)
            end = at + line.words[i].text.length
    }
    return line.text.slice(0, end)
}

/* a line's words grouped so that wrapping never splits one: syllables that
   touch stay together, except in scripts written without spaces */
function wordGroups(words) {
    const unspaced = /[\u2e80-\u9fff\uac00-\ud7af\uff00-\uffef]/
    const out = []
    let joined = false
    for (let i = 0; i < words.length; i++) {
        const w = words[i]
        const part = { text: w.text, space: w.space, index: i }
        if (joined && !unspaced.test(w.text.charAt(0)))
            out[out.length - 1].push(part)
        else
            out.push([part])
        joined = !w.space && !unspaced.test(w.text.charAt(w.text.length - 1))
    }
    return out
}

/* how many leading words of a line are lit at pos. -1 for no word timing
   (plain LRC), so the caller lights the whole line instead */
function wordIndexAt(line, pos) {
    if (!line)
        return -1
    const words = line.words
    if (!words || words.length === 0)
        return -1
    let idx = -1
    for (let i = 0; i < words.length && words[i] && words[i].time <= pos; i++)
        idx = i
    return idx
}
