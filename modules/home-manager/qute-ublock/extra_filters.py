"""Fast parser & domain-indexed cache for rules adblock-rust 0.6 drops or misparses.

Brave's ``adblock-rust`` 0.6.0 (bundled with qutebrowser) natively handles:
- Standard network rules & ``$redirect=`` surrogates
- Standard cosmetic hiding (``##selector``) & exceptions (``#@#selector``)
- ``:style(...)`` rules
- Standard uBO ``##+js(...)`` scriptlets on exact domains
- Generic class/id cosmetic lookup (``hidden_class_id_selectors``)

However, ``adblock-rust`` 0.6.0 drops or misparses:
1. Extended cosmetic rules (``:has()``, ``:has-text()``, ``:upward()``,
   ``:matches-path()``, ``:remove()``).
2. AdGuard scriptlet syntax (``#%#//scriptlet("name", "arg1", ...)``) and
   entity-wildcard domains (``bunkr.*``, ``simpcity.*``, ``gofile.*``).
3. ``$popup`` network rules.
4. ``$denyallow=...`` network rules (e.g. ``*$script,3p,denyallow=...,domain=bunkr.cr``
   which defeats rotating DGA/WebAssembly ad loaders!).
5. Some modern uBO ``$ghide`` rules, causing ``res.generichide`` to falsely
   return ``True`` on every site.

This module extracts all five cleanly in a single linear pass during
``:adblock-update`` and caches them to ``ublock-extra-cache.json``.
"""

from __future__ import annotations

import json
import pathlib
import re
from dataclasses import dataclass, field
from typing import Any
from urllib.parse import urlsplit

from . import resources

_EXTENDED_MARKER = (
    ":has(",
    ":has-text(",
    ":upward(",
    ":remove(",
    ":remove()",
    ":matches-path(",
    ":-abp-has(",
    ":-abp-contains(",
)

_PROCEDURAL_OPS = (
    ":has-text(",
    ":upward(",
    ":remove(",
    ":remove()",
    ":matches-path(",
    ":matches-css(",
    ":matches-css-before(",
    ":matches-css-after(",
    ":xpath(",
    ":min-text-length(",
    ":watch-attr(",
    ":-abp-contains(",
    ":others(",
)

_COSMETIC_RE = re.compile(r"^([^#]*?)(#@#|##)(.+)$")
_AG_SCRIPTLET_RE = re.compile(r"^([^#]*?)(#@%#|#%#)//scriptlet\((.+)\)\s*$")
_UBO_SCRIPTLET_RE = re.compile(r"^([^#]*?)(#@#|##)\+js\((.+)\)\s*$")
_STYLE_SUFFIX_RE = re.compile(r":style\((.+)\)\s*$")
_DOMAIN_ANCHOR_RE = re.compile(r"^\|\|([a-z0-9.*-]+)(?:\^|/)?(.*)$")

CACHE_VERSION = 4


def _domain_keys(host: str) -> list[str]:
    """Return all lookup keys for ``host``: exact ancestors + entity wildcards.

    Example: ``www.bunkr.cr`` -> ``['www.bunkr.cr', 'bunkr.cr', 'cr', 'bunkr.*']``.
    """
    host = host.lower().rstrip(".")
    if not host:
        return []
    parts = host.split(".")
    keys = [".".join(parts[i:]) for i in range(len(parts))]
    # Entity wildcard: eTLD+1 label + ".*" (e.g. "bunkr.cr" -> "bunkr.*")
    if len(parts) >= 2:
        if (
            len(parts) >= 3
            and len(parts[-1]) == 2
            and parts[-2] in ("co", "com", "org", "net", "gov", "edu", "ac")
        ):
            keys.append(f"{parts[-3]}.*")
        else:
            keys.append(f"{parts[-2]}.*")
    return keys


def _etld1(host: str) -> str:
    """Cheap eTLD+1 approximation for third-party checks."""
    parts = host.lower().rstrip(".").split(".")
    if len(parts) <= 2:
        return ".".join(parts)
    if len(parts[-1]) == 2 and parts[-2] in ("co", "com", "org", "net", "gov", "edu", "ac"):
        return ".".join(parts[-3:])
    return ".".join(parts[-2:])


def _parse_domains(raw: str, sep: str = ",") -> tuple[list[str], list[str]]:
    """Parse domain lists, keeping exact domains AND ``entity.*`` wildcards."""
    if not raw:
        return ([], [])
    inc: list[str] = []
    exc: list[str] = []
    for part in raw.split(sep):
        d = part.strip().lower()
        if not d or "/" in d:
            continue
        is_neg = d.startswith("~")
        if is_neg:
            d = d[1:]
        if not d:
            continue
        # Allow entity wildcards like "bunkr.*" but skip arbitrary regex/globs
        if "*" in d and not (d.endswith(".*") and d.count("*") == 1 and len(d) > 2):
            continue
        if is_neg:
            exc.append(d)
        else:
            inc.append(d)
    return (inc, exc)


def _parse_ag_scriptlet_args(raw: str) -> list[str]:
    """Parse ``"name", "arg1", 'arg2'`` from ``//scriptlet(...)``."""
    args: list[str] = []
    i = 0
    n = len(raw)
    while i < n:
        while i < n and raw[i] in " \t,":
            i += 1
        if i >= n:
            break
        q = raw[i]
        if q in ("'", '"'):
            i += 1
            buf: list[str] = []
            while i < n:
                ch = raw[i]
                if ch == "\\" and i + 1 < n:
                    buf.append(raw[i + 1])
                    i += 2
                elif ch == q:
                    i += 1
                    break
                else:
                    buf.append(ch)
                    i += 1
            args.append("".join(buf))
        else:
            start = i
            while i < n and raw[i] != ",":
                i += 1
            args.append(raw[start:i].strip())
    return args


def _has_balanced_parens(s: str) -> bool:
    depth = 0
    in_sq = False
    in_dq = False
    esc = False
    for ch in s:
        if esc:
            esc = False
            continue
        if ch == "\\":
            esc = True
            continue
        if ch == "'" and not in_dq:
            in_sq = not in_sq
        elif ch == '"' and not in_sq:
            in_dq = not in_dq
        elif not in_sq and not in_dq:
            if ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1
                if depth < 0:
                    return False
    return depth == 0 and not in_sq and not in_dq


def _find_matching_paren(s: str, open_idx: int) -> int:
    depth = 0
    in_sq = False
    in_dq = False
    esc = False
    for i in range(open_idx, len(s)):
        ch = s[i]
        if esc:
            esc = False
            continue
        if ch == "\\":
            esc = True
            continue
        if ch == "'" and not in_dq:
            in_sq = not in_sq
        elif ch == '"' and not in_sq:
            in_dq = not in_dq
        elif not in_sq and not in_dq:
            if ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1
                if depth == 0:
                    return i
    return -1


def _find_first_top_level_token(s: str, tokens: tuple[str, ...]) -> int | None:
    depth = 0
    in_sq = False
    in_dq = False
    esc = False
    for i, ch in enumerate(s):
        if esc:
            esc = False
            continue
        if ch == "\\":
            esc = True
            continue
        if ch == "'" and not in_dq:
            in_sq = not in_sq
        elif ch == '"' and not in_sq:
            in_dq = not in_dq
        elif not in_sq and not in_dq:
            if ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1
            elif depth == 0 and ch == ":":
                for tok in tokens:
                    if s.startswith(tok, i):
                        return i
    return None


def _split_top_level_ops(selector: str) -> list[tuple[str, str]] | None:
    if not _has_balanced_parens(selector):
        return None

    ops: list[tuple[str, str]] = []
    rem = selector.strip()

    if rem.startswith(":matches-path("):
        end = _find_matching_paren(rem, len(":matches-path(") - 1)
        if end < 0:
            return None
        ops.append(("matches-path", rem[len(":matches-path(") : end]))
        rem = rem[end + 1 :].strip()

    style_val = None
    m_style = _STYLE_SUFFIX_RE.search(rem)
    if m_style:
        style_val = m_style.group(1).strip()
        rem = rem[: m_style.start()].strip()

    do_remove = False
    if rem.endswith(":remove()"):
        do_remove = True
        rem = rem[: -len(":remove()")].strip()

    proc_names = (
        ":has-text(",
        ":-abp-contains(",
        ":upward(",
        ":has(",
        ":-abp-has(",
    )
    base_end = _find_first_top_level_token(rem, proc_names)
    if base_end is None:
        if not rem:
            return None
        ops.append(("base", rem))
    else:
        base = rem[:base_end].strip() or "*"
        ops.append(("base", base))
        pos = base_end
        while pos < len(rem):
            matched_tok = None
            for tok in proc_names:
                if rem.startswith(tok, pos):
                    matched_tok = tok
                    break
            if matched_tok is None:
                return None
            open_idx = pos + len(matched_tok) - 1
            close_idx = _find_matching_paren(rem, open_idx)
            if close_idx < 0:
                return None
            arg = rem[open_idx + 1 : close_idx].strip()
            op_name = matched_tok[1:-1]
            if op_name == "-abp-contains":
                op_name = "has-text"
            elif op_name == "-abp-has":
                op_name = "has"
            ops.append((op_name, arg))
            pos = close_idx + 1
            while pos < len(rem) and rem[pos].isspace():
                pos += 1

    if do_remove:
        ops.append(("action", "remove"))
    elif style_val is not None:
        ops.append(("style", style_val))
    else:
        ops.append(("action", "hide"))

    return ops


def _matches_path(pattern: str, path_query: str) -> bool:
    neg = pattern.startswith("!")
    if neg:
        pattern = pattern[1:]
    if len(pattern) >= 2 and pattern[0] == "/":
        last = pattern.rfind("/")
        if last > 0:
            body = pattern[1:last]
            flags = re.IGNORECASE if "i" in pattern[last + 1 :] else 0
            try:
                matched = re.search(body, path_query, flags) is not None
                return (not matched) if neg else matched
            except re.error:
                return False
    matched = pattern in path_query
    return (not matched) if neg else matched


@dataclass
class ExtraLookupResult:
    """Extended cosmetic & scriptlet rules resolved for a single URL."""

    css_hide: list[str] = field(default_factory=list)
    css_style: list[tuple[str, str]] = field(default_factory=list)
    procedural: list[list[list[str]]] = field(default_factory=list)
    scriptlets: list[tuple[str, list[str]]] = field(default_factory=list)


class ExtraFilterIndex:
    """Domain-indexed store for rules ``adblock-rust`` 0.6.0 drops."""

    def __init__(self) -> None:
        # domain -> list of [selector, excluded_domains]
        self.css_hide: dict[str, list[list[Any]]] = {}
        # domain -> list of [selector, style_str, excluded_domains]
        self.css_style: dict[str, list[list[Any]]] = {}
        # domain -> list of [ops_list, excluded_domains, raw_body]
        self.procedural: dict[str, list[list[Any]]] = {}
        # domain -> list of [canonical_name, args_list, excluded_domains]
        self.scriptlets: dict[str, list[list[Any]]] = {}
        # domain -> set of excepted raw selectors ("*" for global)
        self.exceptions: dict[str, set[str]] = {}
        # domains explicitly exempted via @@||domain^$generichide / $ghide / $elemhide
        self.generichide_domains: set[str] = set()
        # $popup rules
        self.popup_by_target: dict[str, list[list[Any]]] = {}
        self.popup_by_opener: dict[str, list[list[Any]]] = {}
        self.popup_regexes: list[list[Any]] = []
        self.popup_exceptions: dict[str, list[list[Any]]] = {}
        self._compiled_popup_re: list[tuple[re.Pattern[str], bool, list[str], list[str]]] | None = None
        # $denyallow rules:
        #   first_party_domain -> list of [types_list, third_party_only, denyallow_set_list, exc_domains]
        self.denyallow_rules: dict[str, list[list[Any]]] = {}
        self.rule_count: int = 0
        self.scriptlet_count: int = 0
        self.popup_count: int = 0
        self.denyallow_count: int = 0

    def add_filter_list(self, text: str) -> None:
        """Parse one filter list in a single fast linear pass."""
        for raw_line in text.splitlines():
            line = raw_line.strip()
            if not line or line[0] in ("!", "["):
                continue

            # 1. AdGuard #%#//scriptlet(...) rules
            if "#%#//scriptlet(" in line:
                self._parse_ag_scriptlet(line)
                continue

            # 2. Entity-wildcard uBO ##+js(...) rules (adblock-rust 0.6 drops `foo.*`)
            if "##+js(" in line and ".*" in line.split("##", 1)[0]:
                self._parse_ubo_entity_scriptlet(line)
                continue

            # 3. Network-side $popup / $generichide / $denyallow rules
            if "$" in line and "##" not in line and "#@#" not in line:
                self._parse_network_line(line)
                continue

            # 4. Extended cosmetic rules (:has(), procedural, or entity-wildcard ##)
            if "##" not in line and "#@#" not in line:
                continue
            if "##+js(" in line or "#@#+js(" in line or "##^" in line or "#@#^" in line:
                continue
            has_ext = any(m in line for m in _EXTENDED_MARKER)
            has_entity = ".*" in line.split("#", 1)[0]
            if not has_ext and not has_entity:
                continue

            m = _COSMETIC_RE.match(line)
            if not m:
                continue
            raw_domains, sep, body = m.group(1), m.group(2), m.group(3).strip()
            if not body:
                continue

            inc, exc = _parse_domains(raw_domains, ",")
            if not inc:
                if sep == "#@#":
                    self.exceptions.setdefault("*", set()).add(body)
                continue

            if sep == "#@#":
                for d in inc:
                    self.exceptions.setdefault(d, set()).add(body)
                continue

            norm = body.replace(":-abp-has(", ":has(")
            is_procedural = any(op in norm for op in _PROCEDURAL_OPS)

            if not is_procedural:
                m_st = _STYLE_SUFFIX_RE.search(norm)
                if m_st:
                    sel = norm[: m_st.start()].strip()
                    st = m_st.group(1).strip()
                    if sel and st and _has_balanced_parens(sel):
                        for d in inc:
                            self.css_style.setdefault(d, []).append([sel, st, exc])
                        self.rule_count += 1
                else:
                    if _has_balanced_parens(norm):
                        for d in inc:
                            self.css_hide.setdefault(d, []).append([norm, exc])
                        self.rule_count += 1
            else:
                ops = _split_top_level_ops(norm)
                if ops:
                    ops_json = [[k, v] for k, v in ops]
                    for d in inc:
                        self.procedural.setdefault(d, []).append([ops_json, exc, body])
                    self.rule_count += 1

    def _parse_ag_scriptlet(self, line: str) -> None:
        m = _AG_SCRIPTLET_RE.match(line)
        if not m or m.group(2) != "#%#":
            return
        inc, exc = _parse_domains(m.group(1), ",")
        if not inc:
            return
        parts = _parse_ag_scriptlet_args(m.group(3))
        if not parts:
            return
        canon = resources.resolve_scriptlet_name(parts[0])
        if not canon:
            return
        args = parts[1:]
        for d in inc:
            self.scriptlets.setdefault(d, []).append([canon, args, exc])
        self.scriptlet_count += 1

    def _parse_ubo_entity_scriptlet(self, line: str) -> None:
        m = _UBO_SCRIPTLET_RE.match(line)
        if not m or m.group(2) != "##":
            return
        inc, exc = _parse_domains(m.group(1), ",")
        ent_inc = [d for d in inc if d.endswith(".*")]
        if not ent_inc:
            return
        parts = [p.strip() for p in m.group(3).split(",")]
        if not parts:
            return
        canon = resources.resolve_scriptlet_name(parts[0])
        if not canon:
            return
        args = parts[1:]
        for d in ent_inc:
            self.scriptlets.setdefault(d, []).append([canon, args, exc])
        self.scriptlet_count += 1

    def _parse_network_line(self, line: str) -> None:
        idx = line.rfind("$")
        if idx <= 0:
            return
        pat = line[:idx]
        opts_raw = line[idx + 1 :]
        if not opts_raw:
            return

        if (
            "popup" not in opts_raw
            and "generichide" not in opts_raw
            and "ghide" not in opts_raw
            and "elemhide" not in opts_raw
            and "ehide" not in opts_raw
            and "denyallow=" not in opts_raw
        ):
            return

        is_exc = pat.startswith("@@")
        if is_exc:
            pat = pat[2:]

        opts = [o.strip() for o in opts_raw.split(",") if o.strip()]
        has_popup = False
        has_ghide = False
        third_party = False
        first_party = False
        inc_domains: list[str] = []
        exc_domains: list[str] = []
        denyallow: list[str] = []
        rtypes: list[str] = []

        _TYPE_MAP = {
            "script": "script",
            "subdocument": "sub_frame",
            "frame": "sub_frame",
            "xmlhttprequest": "xhr",
            "xhr": "xhr",
            "image": "image",
            "stylesheet": "stylesheet",
            "media": "media",
        }

        for o in opts:
            ol = o.lower()
            if ol == "popup":
                has_popup = True
            elif ol in ("generichide", "ghide", "elemhide", "ehide"):
                has_ghide = True
            elif ol in ("third-party", "3p"):
                third_party = True
            elif ol in ("~third-party", "1p", "first-party"):
                first_party = True
            elif ol.startswith("domain=") or ol.startswith("from="):
                inc_d, exc_d = _parse_domains(o.split("=", 1)[1], "|")
                inc_domains.extend(inc_d)
                exc_domains.extend(exc_d)
            elif ol.startswith("denyallow="):
                for da in o.split("=", 1)[1].split("|"):
                    da = da.strip().lower()
                    if da:
                        denyallow.append(da)
            elif ol in _TYPE_MAP:
                rtypes.append(_TYPE_MAP[ol])

        # 1. Domain-scoped @@||example.com^$generichide / $ghide
        if is_exc and has_ghide:
            m = _DOMAIN_ANCHOR_RE.match(pat)
            if m and not m.group(2):
                dom = m.group(1).lower().rstrip(".")
                if "." in dom:
                    self.generichide_domains.add(dom)
            for d in inc_domains:
                if "." in d:
                    self.generichide_domains.add(d)

        # 2. $denyallow rules (e.g. *$script,3p,denyallow=...,domain=bunkr.cr|...)
        if not is_exc and denyallow and inc_domains and pat in ("*", "||", "||*", ""):
            entry = [rtypes, third_party, denyallow, exc_domains]
            for d in inc_domains:
                self.denyallow_rules.setdefault(d, []).append(entry)
            self.denyallow_count += 1

        # 3. $popup rules (and @@...$popup exceptions)
        if has_popup and not first_party:
            # Skip $badfilter rules
            if any(o.lower() == "badfilter" for o in opts):
                return
            m = _DOMAIN_ANCHOR_RE.match(pat)
            if is_exc:
                if m:
                    dom = m.group(1).lower().rstrip(".")
                    if "." in dom:
                        self.popup_exceptions.setdefault(dom, []).append(
                            [inc_domains, exc_domains]
                        )
                return

            if len(pat) >= 3 and pat[0] == "/" and pat[-1] == "/":
                # Regex $popup rule (e.g. /^https?:\/\/...\/$/$popup,3p)
                body = pat[1:-1]
                try:
                    re.compile(body)
                    self.popup_regexes.append([body, third_party, inc_domains, exc_domains])
                    self._compiled_popup_re = None
                    self.popup_count += 1
                except re.error:
                    pass
                return

            if m:
                dom = m.group(1).lower().rstrip(".")
                rest = m.group(2).strip("^")
                if "." in dom:
                    self.popup_by_target.setdefault(dom, []).append(
                        [rest, third_party, inc_domains, exc_domains]
                    )
                    self.popup_count += 1
            elif inc_domains:
                needle = "" if pat in ("*", "||", "||*") else pat.strip("|^*")
                for opener in inc_domains:
                    self.popup_by_opener.setdefault(opener, []).append(
                        [needle, third_party, exc_domains]
                    )
                self.popup_count += 1

    def is_generichide(self, url: str) -> bool:
        if not self.generichide_domains:
            return False
        try:
            host = (urlsplit(url).hostname or "").lower()
        except ValueError:
            return False
        for k in _domain_keys(host):
            if k in self.generichide_domains:
                return True
        return False

    def is_denyallow_blocked(
        self, req_url: str, first_party_url: str, rtype: str, fp_host: str = ""
    ) -> bool:
        """O(1) check for ``*$script,3p,denyallow=...,domain=...`` rules."""
        if not self.denyallow_count:
            return False
        if not fp_host:
            try:
                fp_host = (urlsplit(first_party_url).hostname or "").lower()
            except ValueError:
                return False
        if not fp_host:
            return False

        # Fast path: 99%+ of hosts have no $denyallow rules — skip parsing req_url
        fp_keys = _domain_keys(fp_host)
        matched_rules = None
        for k in fp_keys:
            rules = self.denyallow_rules.get(k)
            if rules:
                if matched_rules is None:
                    matched_rules = list(rules)
                else:
                    matched_rules.extend(rules)
        if not matched_rules:
            return False

        try:
            r_host = (urlsplit(req_url).hostname or "").lower()
        except ValueError:
            return False
        if not r_host:
            return False

        is_3p = _etld1(r_host) != _etld1(fp_host)
        fp_key_set = set(fp_keys)
        r_keys = set(_domain_keys(r_host))

        for types, tp_only, allow_list, exc_doms in matched_rules:
            if tp_only and not is_3p:
                continue
            if types and rtype not in types:
                continue
            if exc_doms and fp_key_set.intersection(exc_doms):
                continue
            # If request host is in denyallow, it is ALLOWED by this rule
            if r_keys.intersection(allow_list):
                continue
            return True
        return False

    def is_popup_blocked(self, target_url: str, opener_url: str) -> bool:
        if not self.popup_count:
            return False
        try:
            t_parts = urlsplit(target_url)
            o_parts = urlsplit(opener_url)
        except ValueError:
            return False
        t_host = (t_parts.hostname or "").lower()
        o_host = (o_parts.hostname or "").lower()
        if not t_host or not o_host:
            return False

        is_3p = _etld1(t_host) != _etld1(o_host)
        t_keys = _domain_keys(t_host)
        o_keys = _domain_keys(o_host)
        o_key_set = set(o_keys)

        for k in t_keys:
            for inc_o, exc_o in self.popup_exceptions.get(k, ()):
                if exc_o and o_key_set.intersection(exc_o):
                    continue
                if not inc_o or o_key_set.intersection(inc_o):
                    return False

        t_path = (t_parts.path or "") + (f"?{t_parts.query}" if t_parts.query else "")
        for k in t_keys:
            for path_sub, tp_only, inc_o, exc_o in self.popup_by_target.get(k, ()):
                if tp_only and not is_3p:
                    continue
                if path_sub and path_sub not in t_path:
                    continue
                if exc_o and o_key_set.intersection(exc_o):
                    continue
                if inc_o and not o_key_set.intersection(inc_o):
                    continue
                return True

        for k in o_keys:
            for needle, tp_only, exc_o in self.popup_by_opener.get(k, ()):
                if tp_only and not is_3p:
                    continue
                if exc_o and o_key_set.intersection(exc_o):
                    continue
                if needle and needle not in target_url:
                    continue
                return True

        if self.popup_regexes:
            if self._compiled_popup_re is None:
                compiled = []
                for body, tp_only, inc_o, exc_o in self.popup_regexes:
                    try:
                        compiled.append((re.compile(body, re.IGNORECASE), tp_only, inc_o, exc_o))
                    except re.error:
                        pass
                self._compiled_popup_re = compiled
            for rx, tp_only, inc_o, exc_o in self._compiled_popup_re:
                if tp_only and not is_3p:
                    continue
                if exc_o and o_key_set.intersection(exc_o):
                    continue
                if inc_o and not o_key_set.intersection(inc_o):
                    continue
                if rx.search(target_url):
                    return True

        return False

    def lookup(self, url: str) -> ExtraLookupResult:
        """O(domain_labels) lookup for a URL (~0.005 ms)."""
        res = ExtraLookupResult()
        if not (self.rule_count or self.scriptlet_count):
            return res
        try:
            parts = urlsplit(url)
        except ValueError:
            return res
        host = (parts.hostname or "").lower()
        if not host:
            return res
        path_query = (parts.path or "/") + (f"?{parts.query}" if parts.query else "")

        keys = _domain_keys(host)
        key_set = set(keys)

        exc_selectors: set[str] = set(self.exceptions.get("*", ()))
        for k in keys:
            if k in self.exceptions:
                exc_selectors.update(self.exceptions[k])

        seen_hide: set[str] = set()
        seen_scriptlets: set[tuple[str, tuple[str, ...]]] = set()
        for k in keys:
            for sel, exc_doms in self.css_hide.get(k, ()):
                if sel in seen_hide or sel in exc_selectors:
                    continue
                if exc_doms and key_set.intersection(exc_doms):
                    continue
                seen_hide.add(sel)
                res.css_hide.append(sel)

            for sel, st, exc_doms in self.css_style.get(k, ()):
                if f"{sel}:style({st})" in exc_selectors or sel in exc_selectors:
                    continue
                if exc_doms and key_set.intersection(exc_doms):
                    continue
                res.css_style.append((sel, st))

            for ops, exc_doms, raw_body in self.procedural.get(k, ()):
                if raw_body in exc_selectors:
                    continue
                if exc_doms and key_set.intersection(exc_doms):
                    continue
                if ops and ops[0][0] == "matches-path":
                    if not _matches_path(ops[0][1], path_query):
                        continue
                    ops = ops[1:]
                res.procedural.append(ops)

            for canon, args, exc_doms in self.scriptlets.get(k, ()):
                if exc_doms and key_set.intersection(exc_doms):
                    continue
                sig = (canon, tuple(args))
                if sig in seen_scriptlets:
                    continue
                seen_scriptlets.add(sig)
                res.scriptlets.append((canon, list(args)))

        return res

    def save(self, path: pathlib.Path) -> None:
        payload = {
            "v": CACHE_VERSION,
            "n": self.rule_count,
            "sn": self.scriptlet_count,
            "pn": self.popup_count,
            "dn": self.denyallow_count,
            "h": self.css_hide,
            "s": self.css_style,
            "p": self.procedural,
            "sc": self.scriptlets,
            "e": {k: sorted(v) for k, v in self.exceptions.items()},
            "g": sorted(self.generichide_domains),
            "pt": self.popup_by_target,
            "po": self.popup_by_opener,
            "pr": self.popup_regexes,
            "pe": self.popup_exceptions,
            "da": self.denyallow_rules,
        }
        tmp = path.with_suffix(".tmp")
        tmp.write_text(json.dumps(payload, separators=(",", ":")), encoding="utf-8")
        tmp.replace(path)

    @classmethod
    def load(cls, path: pathlib.Path) -> ExtraFilterIndex:
        idx = cls()
        if not path.is_file():
            return idx
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
            if data.get("v") != CACHE_VERSION:
                return idx
            idx.rule_count = int(data.get("n", 0))
            idx.scriptlet_count = int(data.get("sn", 0))
            idx.popup_count = int(data.get("pn", 0))
            idx.denyallow_count = int(data.get("dn", 0))
            idx.css_hide = data.get("h", {})
            idx.css_style = data.get("s", {})
            idx.procedural = data.get("p", {})
            idx.scriptlets = data.get("sc", {})
            idx.exceptions = {k: set(v) for k, v in data.get("e", {}).items()}
            idx.generichide_domains = set(data.get("g", ()))
            idx.popup_by_target = data.get("pt", {})
            idx.popup_by_opener = data.get("po", {})
            idx.popup_regexes = data.get("pr", [])
            idx.popup_exceptions = data.get("pe", {})
            idx.denyallow_rules = data.get("da", {})
        except Exception:
            return cls()
        return idx
