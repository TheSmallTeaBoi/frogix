"""qute-ublock: high-performance uBlock Origin-like engine for qutebrowser.

Architecture
------------
Reuses Brave's native Rust ``adblock`` engine already loaded in qutebrowser's
``braveadblock`` component — zero giant multi-MB userscript, zero full-DOM
reflow sweeps:

1. **Network + $redirect surrogates (Rust)**:
   Wraps ``braveadblock.ad_blocker`` to register uBO scriptlets and surrogate
   redirect resources. Requests matching ``$redirect=...`` redirect to
   ``data:`` surrogates via ``info.redirect(...)`` instead of hard-blocking,
   preventing breakage and anti-adblock checks while tracking per-host counts.
2. **Pre-navigation per-URL cosmetic CSS & scriptlets (0.02 ms Rust lookup)**:
   Hooks ``WebEnginePage.navigation_request`` (fires BEFORE the response
   arrives) and ``url_changed`` (handles 302 redirects and SPA ``pushState``)
   to install two tiny per-tab ``QWebEngineScript``s at ``DocumentCreation``:
   - ``MainWorld``: ONLY the scriptlets (``##+js(...)``) for this URL.
   - ``ApplicationWorld``: ONLY the specific CSS (``hide_selectors`` +
     ``style_selectors`` + native Chromium 140 ``:has()`` rules) + any
     domain-specific procedural rules.
3. **Incremental generic cosmetic ``domSurveyor`` (Rust + QWebChannel)**:
   When ``generichide`` is ``False``, the isolated ``ApplicationWorld`` runtime
   sends only *new unseen* class/id tokens over ``QWebChannel`` to Python,
   which queries ``engine.hidden_class_id_selectors()`` in Rust (~0.03 ms) and
   appends matched selectors to a CSP-immune ``CSSStyleSheet``.
   When ``generichide`` is ``True`` (YouTube, Reddit, DDG, …), the surveyor is
   completely disabled (0 ms overhead).
4. **Automatic ``:adblock-update`` integration**:
   Taps ``braveadblock._on_download_finished`` / ``_on_lists_downloaded`` so
   ``:adblock-update`` rebuilds the ``:has()``/procedural index and re-registers
   all scriptlet/redirect resources with zero extra network downloads.
"""

from __future__ import annotations

import json
import pathlib
import threading
import time
from collections import OrderedDict
from dataclasses import dataclass
from typing import Any, Optional
from urllib.parse import urlsplit

from PyQt6.QtCore import QObject, QTimer, QUrl, pyqtSlot
from PyQt6.QtWebChannel import QWebChannel
from PyQt6.QtWebEngineCore import QWebEngineScript

from . import extra_filters, panel, resources

# Populated lazily in _start() AFTER qutebrowser's configfiles.py finishes
# (configfiles.py deletes every module added to sys.modules during config.py,
# so importing qutebrowser.components.braveadblock at top-level would bind a
# stale module copy whose ad_blocker stays None forever).
cmdutils: Any = None
config: Any = None
message: Any = None
braveadblock: Any = None
blockutils: Any = None
interceptors: Any = None
log: Any = None
objreg: Any = None
standarddir: Any = None
usertypes: Any = None


def _bind_qutebrowser_modules() -> None:
    global cmdutils, config, message, braveadblock, blockutils
    global interceptors, log, objreg, standarddir, usertypes
    from qutebrowser.api import cmdutils as _cmdutils
    from qutebrowser.api import config as _config
    from qutebrowser.api import message as _message
    from qutebrowser.components import braveadblock as _braveadblock
    from qutebrowser.components.utils import blockutils as _blockutils
    from qutebrowser.extensions import interceptors as _interceptors
    from qutebrowser.utils import log as _log
    from qutebrowser.utils import objreg as _objreg
    from qutebrowser.utils import standarddir as _standarddir
    from qutebrowser.utils import usertypes as _usertypes

    cmdutils = _cmdutils
    config = _config
    message = _message
    braveadblock = _braveadblock
    blockutils = _blockutils
    interceptors = _interceptors
    log = _log
    objreg = _objreg
    standarddir = _standarddir
    usertypes = _usertypes

_RUNTIME_JS_PATH = pathlib.Path(__file__).with_name("cosmetic_runtime.js")
_SCRIPT_NAME_SCRIPTLETS = "_qute_ubo_scriptlets"
_SCRIPT_NAME_COSMETIC = "_qute_ubo_cosmetic"
_SCRIPT_NAME_POPUNDER = "_qute_ubo_popunder"
_MAX_CACHE_ENTRIES = 256

# Blocks synthetic detached `<a target="_blank">` popunder hijacks (e.g.
# abyssplayer's `method: 'anchor'` rotating-domain popunders) in both main
# frames and cross-origin subframes with zero race conditions and zero false
# positives on real user-clicked links or `download` / `blob:` triggers.
_POPUNDER_GUARD_JS = r"""(function(){
'use strict';
if (window.__quteUboPopGuard) return;
window.__quteUboPopGuard = true;
const etld1 = (h) => {
  const p = String(h || '').toLowerCase().replace(/\.$/, '').split('.');
  if (p.length <= 2) return p.join('.');
  if (p[p.length - 1].length === 2 && /^(co|com|org|net|gov|edu|ac)$/.test(p[p.length - 2])) {
    return p.slice(-3).join('.');
  }
  return p.slice(-2).join('.');
};
const origClick = HTMLAnchorElement.prototype.click;
Object.defineProperty(HTMLAnchorElement.prototype, 'click', {
  configurable: true,
  writable: true,
  value: function() {
    try {
      if (
        !this.isConnected &&
        (this.target || '').toLowerCase() === '_blank' &&
        !this.hasAttribute('download')
      ) {
        const raw = this.getAttribute('href') || '';
        if (raw) {
          const u = new URL(raw, location.href);
          if ((u.protocol === 'http:' || u.protocol === 'https:') &&
              etld1(u.hostname) !== etld1(location.hostname)) {
            return;
          }
        }
      }
    } catch (_) {}
    return origClick.apply(this, arguments);
  },
});
})();
"""


def _page_key(url: str) -> str:
    """Normalize a URL for per-page disabling (strip #fragment)."""
    if not url:
        return ""
    return url.split("#", 1)[0]
@dataclass
class _UrlPlan:
    url: str
    host: str
    generichide: bool
    css: str
    scriptlets_js: str
    scriptlet_names: list[str]
    procedural: list[list[list[str]]]
    exceptions: set[str]
    hide_count: int
    style_count: int
    has_count: int
    lookup_ms: float


class _CosmeticBridge(QObject):
    """Exposed to ApplicationWorld via QWebChannel as ``ubo``."""

    def __init__(self, coordinator: "UBlockCoordinator", parent=None) -> None:
        super().__init__(parent)
        self._coord = coordinator

    @pyqtSlot(list, list, str, result=list)
    def queryGeneric(self, classes: list[str], ids: list[str], url: str) -> list[str]:
        return self._coord.query_generic_selectors(classes, ids, url)

    @pyqtSlot(list, str, result=list)
    def checkCollapsible(self, items: list[list[str]], frame_url: str) -> list[str]:
        return self._coord.check_collapsible(items, frame_url)


class UBlockCoordinator(QObject):
    """Singleton coordinator bridging adblock-rust, tabs, and commands."""

    def __init__(self, parent=None) -> None:
        super().__init__(parent)
        self._runtime_template = _RUNTIME_JS_PATH.read_text(encoding="utf-8")
        self._extra_cache_path = pathlib.Path(standarddir.data()) / "ublock-extra-cache.json"
        self._disabled_path = pathlib.Path(standarddir.data()) / "ublock-disabled.json"
        self._extra = extra_filters.ExtraFilterIndex.load(self._extra_cache_path)
        self._pending_extra: Optional[extra_filters.ExtraFilterIndex] = None

        self._plan_cache: OrderedDict[str, _UrlPlan] = OrderedDict()
        self._disabled_hosts: set[str] = set()
        self._disabled_pages: set[str] = set()
        self._load_disabled()
        self._lock = threading.Lock()
        self._active_panel: Optional[panel.UBlockPanel] = None
        self._stats_blocked: dict[str, int] = {}
        self._stats_redirected: dict[str, int] = {}
        self._stats_popups: dict[str, int] = {}
        self._blocked_elements: dict[str, list[str]] = {}
        self._pending_collapse_urls: dict[str, list[str]] = {}
        self._hooked_tabs: set[int] = set()
        self._hooked_windows: set[int] = set()
        self._tab_last_host: dict[int, str] = {}
        self._tab_last_url: dict[int, str] = {}
        self._tab_last_plan_sig: dict[int, tuple] = {}
        self._tab_popunder_on: set[int] = set()
        self._tab_opener: dict[int, str] = {}
        self._tab_window: dict[int, int] = {}
        self._tab_subframes: dict[int, set[str]] = {}
        self._tab_subframe_scripts: dict[int, set[str]] = {}

        self._bridge = _CosmeticBridge(self, parent=self)

        self._resource_count = 0
        self._hook_braveadblock()
        self._hook_all_windows()

        # Poll occasionally for newly opened windows (cheap O(windows) check)
        self._win_timer = QTimer(self)
        self._win_timer.setInterval(2000)
        self._win_timer.timeout.connect(self._hook_all_windows)
        self._win_timer.start()

        # Flush newly blocked iframe/img collapse deltas from IO thread -> GUI
        self._collapse_timer = QTimer(self)
        self._collapse_timer.setInterval(500)
        self._collapse_timer.timeout.connect(self._flush_collapses)
        self._collapse_timer.start()

    def _load_disabled(self) -> None:
        if not self._disabled_path.is_file():
            return
        try:
            data = json.loads(self._disabled_path.read_text(encoding="utf-8"))
            self._disabled_hosts = set(data.get("hosts", ()))
            self._disabled_pages = set(data.get("pages", ()))
        except Exception:
            pass

    def _save_disabled(self) -> None:
        try:
            tmp = self._disabled_path.with_suffix(".tmp")
            tmp.write_text(
                json.dumps(
                    {
                        "hosts": sorted(self._disabled_hosts),
                        "pages": sorted(self._disabled_pages),
                    },
                    indent=2,
                ),
                encoding="utf-8",
            )
            tmp.replace(self._disabled_path)
        except OSError:
            log.misc.exception("qute-ublock: failed saving disabled list")

    def is_host_disabled(self, host: str) -> bool:
        return host.lower() in self._disabled_hosts

    def is_page_disabled(self, url: str) -> bool:
        return _page_key(url) in self._disabled_pages

    def is_url_disabled(self, url: str) -> bool:
        if not url:
            return False
        if _page_key(url) in self._disabled_pages:
            return True
        try:
            host = (urlsplit(url).hostname or "").lower()
        except ValueError:
            return False
        return host in self._disabled_hosts

    # -----------------------------------------------------------------------
    # 1. Hook qutebrowser's built-in BraveAdBlocker
    # -----------------------------------------------------------------------
    def _engine(self):
        blocker = braveadblock.ad_blocker
        if blocker is None:
            return None
        return getattr(blocker, "_engine", None)

    def _hook_braveadblock(self) -> None:
        blocker = braveadblock.ad_blocker
        if blocker is None:
            return

        eng = self._engine()
        if eng is not None:
            self._resource_count = resources.register_resources(eng)

        if getattr(blocker, "_qute_ubo_hooked", False):
            return
        blocker._qute_ubo_hooked = True

        # Wrap filter_request to support $redirect= surrogates + host stats
        orig_filter = blocker.filter_request
        coord = self

        def _wrapped_filter_request(info) -> None:
            if not blocker.enabled:
                return
            first_party = info.first_party_url
            req_url = info.request_url
            if (
                first_party is None
                or not first_party.isValid()
                or first_party.scheme() == "file"
            ):
                return
            host = first_party.host().lower()
            fp_str = first_party.toString()
            if host in coord._disabled_hosts or _page_key(fp_str) in coord._disabled_pages:
                return
            if not config.get("content.blocking.enabled", url=first_party):
                return

            engine = coord._engine()
            if engine is None:
                orig_filter(info)
                return

            rtype = braveadblock._resource_type_to_string(info.resource_type)
            req_str = req_url.toString()

            # Check $denyallow third-party rules (e.g. *$script,3p,denyallow=...,domain=bunkr.cr)
            # which adblock-rust 0.6.0 drops and which defeat rotating DGA ad loaders.
            if coord._extra.is_denyallow_blocked(req_str, fp_str, rtype, fp_host=host):
                with coord._lock:
                    coord._stats_blocked[host] = coord._stats_blocked.get(host, 0) + 1
                    if rtype in ("sub_frame", "image", "object"):
                        buf = coord._blocked_elements.setdefault(host, [])
                        if req_str not in buf:
                            buf.append(req_str)
                            if len(buf) > 120:
                                del buf[:-120]
                            coord._pending_collapse_urls.setdefault(host, []).append(req_str)
                info.block()
                return

            res = engine.check_network_urls(req_str, fp_str, rtype)
            if not res.matched:
                return
            if res.exception is not None and not res.important:
                return
            if blockutils.is_whitelisted_url(req_url):
                return

            if res.redirect:
                try:
                    info.redirect(QUrl(res.redirect), ignore_unsupported=True)
                    with coord._lock:
                        coord._stats_redirected[host] = coord._stats_redirected.get(host, 0) + 1
                    return
                except Exception:
                    pass

            with coord._lock:
                coord._stats_blocked[host] = coord._stats_blocked.get(host, 0) + 1
                if rtype in ("sub_frame", "image", "object"):
                    buf = coord._blocked_elements.setdefault(host, [])
                    if req_str not in buf:
                        buf.append(req_str)
                        if len(buf) > 120:
                            del buf[:-120]
                        coord._pending_collapse_urls.setdefault(host, []).append(req_str)
            info.block()

        blocker.filter_request = _wrapped_filter_request
        # braveadblock.init() already registered the bound method in
        # interceptors._interceptors; swap it in-place so we do not double-run
        # Rust matching and so $redirect / :ublock-toggle actually take effect.
        replaced = False
        for i, fn in enumerate(interceptors._interceptors):
            if fn == orig_filter:
                interceptors._interceptors[i] = _wrapped_filter_request
                replaced = True
                break
        if not replaced:
            interceptors.register(_wrapped_filter_request)

        # Wrap :adblock-update hooks so extra :has()/procedural rules rebuild
        # automatically from the same download stream with zero extra fetches.
        orig_on_dl = blocker._on_download_finished
        orig_on_done = blocker._on_lists_downloaded

        def _wrapped_on_download_finished(fileobj, filter_set) -> None:
            if coord._pending_extra is None:
                coord._pending_extra = extra_filters.ExtraFilterIndex()
            try:
                fileobj.seek(0)
                raw = fileobj.read()
                if isinstance(raw, bytes):
                    text = raw.decode("utf-8", errors="ignore")
                else:
                    text = str(raw)
                coord._pending_extra.add_filter_list(text)
            except Exception:
                log.network.debug("qute-ublock: failed parsing extra rules from list")
            finally:
                try:
                    fileobj.seek(0)
                except Exception:
                    pass
            orig_on_dl(fileobj, filter_set)

        def _wrapped_on_lists_downloaded(done_count, filter_set) -> None:
            orig_on_done(done_count, filter_set)
            eng_new = coord._engine()
            if eng_new is not None:
                coord._resource_count = resources.register_resources(eng_new)
            if coord._pending_extra is not None:
                coord._extra = coord._pending_extra
                coord._pending_extra = None
                try:
                    coord._extra.save(coord._extra_cache_path)
                except OSError:
                    log.network.exception("qute-ublock: failed saving extra filter cache")
            coord._plan_cache.clear()
            message.info(
                f"qute-ublock: loaded {coord._resource_count} resources, "
                f"{coord._extra.rule_count} extended cosmetic, "
                f"{coord._extra.scriptlet_count} AG/entity scriptlets, "
                f"{coord._extra.denyallow_count} $denyallow & "
                f"{coord._extra.popup_count} $popup rules."
            )

        blocker._on_download_finished = _wrapped_on_download_finished
        blocker._on_lists_downloaded = _wrapped_on_lists_downloaded

    # -----------------------------------------------------------------------
    # 2. Per-URL cosmetic & scriptlet planning (cached, ~0.02 ms uncached)
    # -----------------------------------------------------------------------
    def _build_plan(self, url: str) -> Optional[_UrlPlan]:
        if not url or not (url.startswith("http://") or url.startswith("https://")):
            return None
        try:
            host = (urlsplit(url).hostname or "").lower()
        except ValueError:
            return None
        if not host or host in self._disabled_hosts or _page_key(url) in self._disabled_pages:
            return None

        # Cache key: host + path (path matters for :matches-path procedural rules)
        cached = self._plan_cache.get(url)
        if cached is not None:
            self._plan_cache.move_to_end(url)
            return cached

        eng = self._engine()
        if eng is None:
            return None

        t0 = time.perf_counter()
        res = eng.url_cosmetic_resources(url)
        extra_res = self._extra.lookup(url)
        dt_ms = (time.perf_counter() - t0) * 1000.0

        css_parts: list[str] = []
        hide_list = sorted(res.hide_selectors)
        if hide_list:
            css_parts.append(",\n".join(hide_list) + " { display: none !important; }")
        if extra_res.css_hide:
            css_parts.append(",\n".join(extra_res.css_hide) + " { display: none !important; }")
        for sel, decls in res.style_selectors.items():
            for d in decls:
                css_parts.append(f"{sel} {{ {d} }}")
        for sel, st in extra_res.css_style:
            css_parts.append(f"{sel} {{ {st} }}")

        raw_script = res.injected_script or ""
        if extra_res.scriptlets:
            extra_calls = resources.format_scriptlet_calls(extra_res.scriptlets)
            raw_script = f"{raw_script}\n{extra_calls}" if raw_script else extra_calls
        scriptlets_js = resources.compile_scriptlet_bundle(raw_script)
        scriptlet_names = resources.used_scriptlet_names(raw_script)

        # Note: adblock-rust 0.6.0 misparses some modern uBO $ghide rules as
        # global exceptions (returning generichide=True on every site). Use our
        # accurate domain-scoped $generichide set from extra_filters instead.
        generichide = self._extra.is_generichide(url)

        plan = _UrlPlan(
            url=url,
            host=host,
            generichide=generichide,
            css="\n".join(css_parts),
            scriptlets_js=scriptlets_js,
            scriptlet_names=scriptlet_names,
            procedural=extra_res.procedural,
            exceptions=set(res.exceptions),
            hide_count=len(hide_list),
            style_count=len(res.style_selectors) + len(extra_res.css_style),
            has_count=len(extra_res.css_hide),
            lookup_ms=dt_ms,
        )
        self._plan_cache[url] = plan
        if len(self._plan_cache) > _MAX_CACHE_ENTRIES:
            self._plan_cache.popitem(last=False)
        return plan

    def query_generic_selectors(
        self, classes: list[str], ids: list[str], url: str
    ) -> list[str]:
        """Called from ApplicationWorld via QWebChannel."""
        eng = self._engine()
        if eng is None or not (classes or ids):
            return []
        try:
            host = (urlsplit(url).hostname or "").lower()
        except ValueError:
            return []
        if host in self._disabled_hosts or _page_key(url) in self._disabled_pages:
            return []
        plan = self._build_plan(url)
        if plan is None or plan.generichide:
            return []
        try:
            return list(eng.hidden_class_id_selectors(classes, ids, plan.exceptions))
        except Exception:
            return []

    def check_collapsible(self, items: list[list[str]], frame_url: str) -> list[str]:
        """uBO domCollapser backend: return URLs among ``items`` that are blocked."""
        if not items or not frame_url:
            return []
        try:
            fp_host = (urlsplit(frame_url).hostname or "").lower()
        except ValueError:
            return []
        if not fp_host or fp_host in self._disabled_hosts or _page_key(frame_url) in self._disabled_pages:
            return []

        eng = self._engine()
        with self._lock:
            blocked_cache = set(self._blocked_elements.get(fp_host, ()))
        # Also check qutebrowser's hostblock component if active
        hb = None
        try:
            from qutebrowser.components import hostblock as _hb
            hb = getattr(_hb, "host_blocker", None)
        except Exception:
            pass

        out: list[str] = []
        for pair in items:
            if not isinstance(pair, (list, tuple)) or len(pair) != 2:
                continue
            rtype, url = str(pair[0]), str(pair[1])
            if not url:
                continue
            if url in blocked_cache:
                out.append(url)
                continue
            if self._extra.is_denyallow_blocked(url, frame_url, rtype, fp_host=fp_host):
                out.append(url)
                continue
            if eng is not None:
                res = eng.check_network_urls(url, frame_url, rtype)
                if res.matched and (res.exception is None or res.important):
                    out.append(url)
                    continue
            if hb is not None and getattr(hb, "enabled", False):
                try:
                    if hb._is_blocked(QUrl(url), QUrl(frame_url)):
                        out.append(url)
                        continue
                except Exception:
                    pass
        return out
    # -----------------------------------------------------------------------
    # 3. Per-tab QWebEngineScript + QWebChannel wiring
    # -----------------------------------------------------------------------
    def _hook_all_windows(self) -> None:
        for win_id in list(objreg.window_registry):
            if win_id in self._hooked_windows:
                continue
            try:
                tb = objreg.get("tabbed-browser", scope="window", window=win_id)
            except objreg.RegistryUnavailableError:
                continue
            self._hooked_windows.add(win_id)
            tb.new_tab.connect(lambda tab, idx=-1, wid=win_id: self._on_new_tab(tab, idx, wid))
            for tab in tb.widgets():
                self._hook_tab(tab, win_id)

    def _on_new_tab(self, tab, _index: int = -1, win_id: int = 0) -> None:
        self._hook_tab(tab, win_id)

    def _hook_tab(self, tab, win_id: int = 0) -> None:
        tid = id(tab)
        if tid in self._hooked_tabs:
            return
        widget = getattr(tab, "_widget", None)
        if widget is None or not hasattr(widget, "page"):
            return
        page = widget.page()
        if page is None:
            return

        self._hooked_tabs.add(tid)
        self._tab_window[tid] = win_id
        # Share a single per-page QWebChannel in ApplicationWorld (reusing one
        # if another plugin like qute-darkreader already attached it; sharing
        # one channel across *different* pages causes transport contention).
        try:
            channel = page.webChannel()
            if channel is None:
                channel = QWebChannel(page)
                page.setWebChannel(
                    channel, QWebEngineScript.ScriptWorldId.ApplicationWorld
                )
            channel.registerObject("ubo", self._bridge)
            page._qute_ubo_channel = channel
        except Exception:
            pass

        # Wrap createWindow so popups / click-hijack new tabs know their opener URL
        if not getattr(widget, "_qute_ubo_cw_hooked", False):
            widget._qute_ubo_cw_hooked = True
            orig_cw = widget.createWindow
            coord = self

            def _wrapped_create_window(wintype, _orig=orig_cw, _src=tab):
                new_widget = _orig(wintype)
                if new_widget is not None:
                    opener_url = _src.url().toString()
                    if opener_url.startswith(("http://", "https://")):
                        new_widget._qute_ubo_opener_url = opener_url
                        new_widget._qute_ubo_opener_subs = list(
                            coord._tab_subframes.get(id(_src), ())
                        )
                return new_widget

            widget.createWindow = _wrapped_create_window

        if hasattr(page, "navigation_request"):
            page.navigation_request.connect(
                lambda nav, t=tab: self._on_navigation_request(t, nav)
            )
        tab.url_changed.connect(lambda url, t=tab: self._on_url_changed(t, url))
        tab.load_finished.connect(lambda _ok, t=tab: self._on_load_finished(t))
        tab.destroyed.connect(lambda _obj=None, i=tid: self._cleanup_tab(i))

        # Apply immediately to already-open tabs
        cur_url = tab.url().toString()
        if cur_url.startswith(("http://", "https://")):
            self._prepare_tab(tab, cur_url, push_live=True)

    def _cleanup_tab(self, tid: int) -> None:
        self._hooked_tabs.discard(tid)
        self._tab_last_host.pop(tid, None)
        self._tab_last_url.pop(tid, None)
        self._tab_last_plan_sig.pop(tid, None)
        self._tab_popunder_on.discard(tid)
        self._tab_opener.pop(tid, None)
        self._tab_window.pop(tid, None)
        self._tab_subframes.pop(tid, None)
        self._tab_subframe_scripts.pop(tid, None)

    def _flush_collapses(self) -> None:
        with self._lock:
            if not self._pending_collapse_urls:
                return
            pending = self._pending_collapse_urls
            self._pending_collapse_urls = {}
        for win_id in list(objreg.window_registry):
            try:
                tb = objreg.get("tabbed-browser", scope="window", window=win_id)
            except objreg.RegistryUnavailableError:
                continue
            for tab in tb.widgets():
                h = tab.url().host().lower()
                urls = pending.get(h)
                if urls:
                    self._push_collapses_to_tab(tab, urls)

    def _push_collapses_to_tab(self, tab, urls: list[str] | None = None) -> None:
        if urls is None:
            host = tab.url().host().lower()
            with self._lock:
                urls = list(self._blocked_elements.get(host, ()))
        if not urls:
            return
        js = f"window.__quteUboCollapse && window.__quteUboCollapse({json.dumps(urls)});"
        try:
            tab.run_js_async(js, world=usertypes.JsWorld.application)
        except Exception:
            pass

    def _on_load_finished(self, tab) -> None:
        # Clear popup-opener tracking only after the tab finishes loading
        # (so multi-hop 302 redirectors are checked at every hop!).
        widget = getattr(tab, "_widget", None)
        if widget is not None:
            widget._qute_ubo_opener_url = None
            widget._qute_ubo_opener_subs = None
        self._push_collapses_to_tab(tab)

    def _is_popup_blocked(
        self, target_url: str, opener_url: str, subframe_urls: list[str] | None = None
    ) -> bool:
        try:
            o_host = (urlsplit(opener_url).hostname or "").lower()
        except ValueError:
            return False
        if not o_host or o_host in self._disabled_hosts or _page_key(opener_url) in self._disabled_pages:
            return False
        # 1. Explicit $popup rules against opener AND any embedded subframe origins
        candidates = [opener_url]
        if subframe_urls:
            candidates.extend(subframe_urls)
        for src_url in candidates:
            if self._extra.is_popup_blocked(target_url, src_url):
                return True
        # 2. Known ad/tracker network destination opened as a third-party popup
        #    (checked against adblock-rust sub_frame/document/script + hostblock)
        try:
            t_host = (urlsplit(target_url).hostname or "").lower()
        except ValueError:
            return False
        if t_host and extra_filters._etld1(t_host) != extra_filters._etld1(o_host):
            eng = self._engine()
            if eng is not None:
                for rt in ("sub_frame", "main_frame", "script"):
                    res = eng.check_network_urls(target_url, opener_url, rt)
                    if res.matched and (res.exception is None or res.important):
                        return True
            try:
                from qutebrowser.components import hostblock as _hb
                hb = getattr(_hb, "host_blocker", None)
                if hb is not None and getattr(hb, "enabled", False):
                    if hb._is_blocked(QUrl(target_url), QUrl(opener_url)):
                        return True
            except Exception:
                pass
        return False

    def _close_popup_tab(self, tab) -> None:
        tid = id(tab)
        win_id = self._tab_window.get(tid)
        for wid in ([win_id] if win_id is not None else list(objreg.window_registry)):
            try:
                tb = objreg.get("tabbed-browser", scope="window", window=wid)
            except objreg.RegistryUnavailableError:
                continue
            if tab in tb.widgets() and len(tb.widgets()) > 1:
                try:
                    tb.close_tab(tab)
                except Exception:
                    pass
                return

    def _on_navigation_request(self, tab, navigation) -> None:
        url = navigation.url.toString()
        if not getattr(navigation, "is_main_frame", True):
            # Subframe navigation (e.g. embedded video players like
            # abyssplayer.com / asmrfreeplayer.fun): record origin and inject
            # host-guarded scriptlets if any match.
            if url.startswith(("http://", "https://")):
                self._tab_subframes.setdefault(id(tab), set()).add(url)
                self._prepare_subframe(tab, url)
            return

        # Reset subframe list & remove stale subframe scripts on new main-frame nav
        tid = id(tab)
        self._tab_subframes.pop(tid, None)
        self._clear_subframe_scripts(tab)

        # Check if this tab was spawned via createWindow() as a popup.
        # Keep opener_url until load_finished so multi-hop 302 redirectors
        # are checked on EVERY hop (just like uBO's pagestore).
        widget = getattr(tab, "_widget", None)
        opener_url = getattr(widget, "_qute_ubo_opener_url", None) if widget is not None else None
        if opener_url and url.startswith(("http://", "https://")):
            opener_subs = getattr(widget, "_qute_ubo_opener_subs", None)
            if self._is_popup_blocked(url, opener_url, opener_subs):
                navigation.accepted = False
                widget._qute_ubo_opener_url = None
                widget._qute_ubo_opener_subs = None
                o_host = (urlsplit(opener_url).hostname or "").lower()
                self._stats_popups[o_host] = self._stats_popups.get(o_host, 0) + 1
                log.network.debug("qute-ublock: blocked popup %s from %s", url, opener_url)
                QTimer.singleShot(0, lambda t=tab: self._close_popup_tab(t))
                return

        self._prepare_tab(tab, url, push_live=False)

    def _clear_subframe_scripts(self, tab) -> None:
        tid = id(tab)
        names = self._tab_subframe_scripts.pop(tid, None)
        if not names:
            return
        widget = getattr(tab, "_widget", None)
        if widget is None:
            return
        try:
            page = widget.page()
        except RuntimeError:
            return
        if page is None:
            return
        scripts = page.scripts()
        for name in names:
            for existing in scripts.find(name):
                scripts.remove(existing)

    def _prepare_subframe(self, tab, subframe_url: str) -> None:
        """Install host-guarded scriptlets and cosmetic CSS for cross-origin subframes."""
        plan = self._build_plan(subframe_url)
        if plan is None or (not plan.scriptlets_js and not plan.css):
            return
        tid = id(tab)
        sub_scripts = self._tab_subframe_scripts.setdefault(tid, set())
        sc_name = f"_qute_ubo_sub_{plan.host}"
        css_name = f"_qute_ubo_subcss_{plan.host}"
        if (not plan.scriptlets_js or sc_name in sub_scripts) and (
            not plan.css or css_name in sub_scripts
        ):
            return
        # Cap subframe scripts per tab so ad-heavy pages cannot bloat page.scripts()
        if len(sub_scripts) >= 32:
            return
        widget = getattr(tab, "_widget", None)
        if widget is None:
            return
        try:
            page = widget.page()
        except RuntimeError:
            return
        if page is None:
            return
        host_guard = (
            f"location.hostname === {json.dumps(plan.host)} || "
            f"location.hostname.endsWith({json.dumps('.' + plan.host)})"
        )
        if plan.scriptlets_js and sc_name not in sub_scripts:
            guarded = f"if ({host_guard}) {{\n{plan.scriptlets_js}\n}}"
            self._replace_page_script(
                page,
                sc_name,
                guarded,
                QWebEngineScript.ScriptWorldId.MainWorld,
                subframes=True,
            )
            sub_scripts.add(sc_name)
        if plan.css and css_name not in sub_scripts:
            css_json = json.dumps(plan.css)
            sub_css_js = (
                f"if ({host_guard}) {{ (function(){{\n"
                f"  try {{\n"
                f"    const s = new CSSStyleSheet();\n"
                f"    s.replaceSync({css_json});\n"
                f"    document.adoptedStyleSheets = [...document.adoptedStyleSheets, s];\n"
                f"  }} catch (_) {{\n"
                f"    const el = document.createElement('style');\n"
                f"    el.textContent = {css_json};\n"
                f"    (document.head || document.documentElement).appendChild(el);\n"
                f"  }}\n"
                f"}})(); }}"
            )
            self._replace_page_script(
                page,
                css_name,
                sub_css_js,
                QWebEngineScript.ScriptWorldId.ApplicationWorld,
                subframes=True,
            )
            sub_scripts.add(css_name)

    def _on_url_changed(self, tab, qurl: QUrl) -> None:
        url = qurl.toString()
        if not url.startswith(("http://", "https://")):
            return
        # Catch HTTP 302 server redirects inside newly spawned popup tabs
        widget = getattr(tab, "_widget", None)
        opener_url = getattr(widget, "_qute_ubo_opener_url", None) if widget is not None else None
        if opener_url:
            opener_subs = getattr(widget, "_qute_ubo_opener_subs", None)
            if self._is_popup_blocked(url, opener_url, opener_subs):
                widget._qute_ubo_opener_url = None
                widget._qute_ubo_opener_subs = None
                o_host = (urlsplit(opener_url).hostname or "").lower()
                self._stats_popups[o_host] = self._stats_popups.get(o_host, 0) + 1
                log.network.debug("qute-ublock: blocked redirected popup %s from %s", url, opener_url)
                QTimer.singleShot(0, lambda t=tab: self._close_popup_tab(t))
                return
        try:
            host = (urlsplit(url).hostname or "").lower()
        except ValueError:
            return
        tid = id(tab)
        # Skip if _on_navigation_request already prepared this exact URL
        if self._tab_last_url.get(tid) == url:
            return
        prev = self._tab_last_host.get(tid)
        # Re-apply on cross-host redirect or SPA navigation
        self._prepare_tab(tab, url, push_live=(prev is not None))

    def _replace_page_script(
        self,
        page,
        name: str,
        code: str,
        world: QWebEngineScript.ScriptWorldId,
        *,
        subframes: bool = False,
    ) -> None:
        scripts = page.scripts()
        for existing in scripts.find(name):
            scripts.remove(existing)
        if not code:
            return
        sc = QWebEngineScript()
        sc.setName(name)
        sc.setInjectionPoint(QWebEngineScript.InjectionPoint.DocumentCreation)
        sc.setWorldId(world)
        sc.setRunsOnSubFrames(subframes)
        sc.setSourceCode(code)
        scripts.insert(sc)

    def _prepare_tab(self, tab, url: str, *, push_live: bool) -> None:
        widget = getattr(tab, "_widget", None)
        if widget is None:
            return
        try:
            page = widget.page()
        except RuntimeError:
            return
        if page is None:
            return

        plan = self._build_plan(url)
        tid = id(tab)
        self._tab_last_url[tid] = url
        if plan is None:
            if self._tab_last_plan_sig.pop(tid, None) is not None or tid in self._tab_popunder_on:
                self._tab_last_host.pop(tid, None)
                self._tab_popunder_on.discard(tid)
                self._replace_page_script(
                    page, _SCRIPT_NAME_SCRIPTLETS, "", QWebEngineScript.ScriptWorldId.MainWorld
                )
                self._replace_page_script(
                    page, _SCRIPT_NAME_POPUNDER, "", QWebEngineScript.ScriptWorldId.MainWorld
                )
                self._replace_page_script(
                    page,
                    _SCRIPT_NAME_COSMETIC,
                    "",
                    QWebEngineScript.ScriptWorldId.ApplicationWorld,
                )
            return

        plan_sig = (
            plan.host,
            plan.generichide,
            plan.css,
            plan.scriptlets_js,
            len(plan.procedural),
        )
        # Skip redundant page.scripts() IPC & live JS re-injection on SPA
        # pushState / hash changes where the active rules did not change.
        if self._tab_last_plan_sig.get(tid) == plan_sig:
            return

        self._tab_last_host[tid] = plan.host
        self._tab_last_plan_sig[tid] = plan_sig

        # 1. Scriptlets in MainWorld at DocumentCreation (main frame only so
        #    subframes run their own host-guarded scriptlets cleanly)
        self._replace_page_script(
            page,
            _SCRIPT_NAME_SCRIPTLETS,
            plan.scriptlets_js,
            QWebEngineScript.ScriptWorldId.MainWorld,
            subframes=False,
        )

        # 1b. Detached third-party `<a target="_blank">.click()` popunder guard
        #     (installed once per tab; identical for all enabled pages)
        if tid not in self._tab_popunder_on:
            self._replace_page_script(
                page,
                _SCRIPT_NAME_POPUNDER,
                _POPUNDER_GUARD_JS,
                QWebEngineScript.ScriptWorldId.MainWorld,
                subframes=True,
            )
            self._tab_popunder_on.add(tid)

        # 2. Cosmetic CSS + surveyor + procedural in ApplicationWorld at DocumentCreation
        with self._lock:
            blocked_snapshot = list(self._blocked_elements.get(plan.host, ()))
        payload = {
            "enabled": True,
            "generichide": plan.generichide,
            "css": plan.css,
            "procedural": plan.procedural,
            "blocked": blocked_snapshot,
        }
        payload_json = json.dumps(payload, separators=(",", ":"))
        cosmetic_js = self._runtime_template.replace("__INIT_JSON__", payload_json, 1)
        self._replace_page_script(
            page,
            _SCRIPT_NAME_COSMETIC,
            cosmetic_js,
            QWebEngineScript.ScriptWorldId.ApplicationWorld,
        )

        if push_live:
            live_js = (
                f"if (window.__quteUboUpdate) {{ window.__quteUboUpdate({payload_json}); }} "
                f"else {{ {cosmetic_js} }}"
            )
            try:
                tab.run_js_async(live_js, world=usertypes.JsWorld.application)
            except Exception:
                pass

    # -----------------------------------------------------------------------
    # 4. User-facing actions (exposed as qutebrowser :ublock-* commands)
    # -----------------------------------------------------------------------
    def status_for_tab(self, tab) -> str:
        url = tab.url().toString()
        host = tab.url().host().lower()
        if host in self._disabled_hosts:
            return f"qute-ublock: DISABLED on site {host} (:ublock-panel or :ublock-toggle to re-enable)"
        if _page_key(url) in self._disabled_pages:
            return f"qute-ublock: DISABLED on this page (:ublock-panel or :ublock-toggle-page to re-enable)"
        plan = self._build_plan(url)
        blocked = self._stats_blocked.get(host, 0)
        redir = self._stats_redirected.get(host, 0)
        popups = self._stats_popups.get(host, 0)
        collapsed = len(self._blocked_elements.get(host, ()))
        if plan is None:
            return f"qute-ublock: inactive on {url} | resources={self._resource_count}"
        extra_note = (
            f"extra={self._extra.rule_count},ag_sc={self._extra.scriptlet_count},"
            f"denyallow={self._extra.denyallow_count},popups_rules={self._extra.popup_count}"
            if (self._extra.rule_count or self._extra.popup_count or self._extra.denyallow_count)
            else "extra=0 (run :adblock-update to index v3 cache)"
        )
        return (
            f"qute-ublock [{host}]: net_blocked={blocked}, redirected={redir}, "
            f"popups={popups}, collapsed={collapsed}, "
            f"css_hide={plan.hide_count}, css_has={plan.has_count}, css_style={plan.style_count}, "
            f"procedural={len(plan.procedural)}, scriptlets={len(plan.scriptlet_names)}"
            f"({','.join(plan.scriptlet_names[:4])}), "
            f"generichide={plan.generichide}, lookup={plan.lookup_ms:.2f}ms | {extra_note}"
        )

    def stats_dict_for_tab(self, tab) -> dict[str, int]:
        url = tab.url().toString()
        host = tab.url().host().lower()
        plan = self._build_plan(url)
        return {
            "blocked": self._stats_blocked.get(host, 0),
            "redirected": self._stats_redirected.get(host, 0),
            "popups": self._stats_popups.get(host, 0),
            "collapsed": len(self._blocked_elements.get(host, ())),
            "css": (plan.hide_count + plan.has_count + plan.style_count) if plan else 0,
            "scriptlets": len(plan.scriptlet_names) if plan else 0,
        }

    def toggle_host(self, tab) -> None:
        host = tab.url().host().lower()
        if not host:
            message.warning("qute-ublock: no host on current tab")
            return
        if host in self._disabled_hosts:
            self._disabled_hosts.remove(host)
            message.info(f"qute-ublock: ENABLED on site {host}")
        else:
            self._disabled_hosts.add(host)
            message.info(f"qute-ublock: DISABLED on site {host} (persisted)")
        self._save_disabled()
        self._plan_cache.clear()
        tab.reload()

    def toggle_page(self, tab) -> None:
        url = tab.url().toString()
        key = _page_key(url)
        if not key or not key.startswith(("http://", "https://")):
            message.warning("qute-ublock: cannot toggle on this URL")
            return
        if key in self._disabled_pages:
            self._disabled_pages.remove(key)
            message.info("qute-ublock: ENABLED on this page")
        else:
            self._disabled_pages.add(key)
            message.info("qute-ublock: DISABLED on this page (persisted)")
        self._save_disabled()
        self._plan_cache.clear()
        tab.reload()

    def toggle_cosmetic_tab(self, tab) -> None:
        tab.run_js_async(
            "window.__quteUboToggleCosmetic && window.__quteUboToggleCosmetic()",
            world=usertypes.JsWorld.application,
            callback=lambda on: message.info(
                f"qute-ublock: cosmetic filtering {'ON' if on else 'OFF'} on this tab"
            ),
        )

    def start_zapper(self, tab) -> None:
        tab.run_js_async(
            "window.__quteUboZap && window.__quteUboZap()",
            world=usertypes.JsWorld.application,
        )
        message.info("qute-ublock: click an element to zap it (Esc to cancel)")

    def toggle_panel(self, tab, win_id: int) -> None:
        if self._active_panel is not None:
            try:
                self._active_panel.close()
            except RuntimeError:
                pass
            self._active_panel = None
            return
        try:
            win = objreg.get("main-window", scope="window", window=win_id)
        except objreg.RegistryUnavailableError:
            message.warning("qute-ublock: could not find window for panel")
            return
        p = panel.UBlockPanel(win, self, tab, config)
        self._active_panel = p
        p.destroyed.connect(lambda _obj=None: setattr(self, "_active_panel", None))

    def reload_all(self) -> None:
        eng = self._engine()
        if eng is not None:
            self._resource_count = resources.register_resources(eng)
        self._extra = extra_filters.ExtraFilterIndex.load(self._extra_cache_path)
        self._plan_cache.clear()
        self._tab_last_url.clear()
        self._tab_last_plan_sig.clear()
        for win_id in list(objreg.window_registry):
            try:
                tb = objreg.get("tabbed-browser", scope="window", window=win_id)
            except objreg.RegistryUnavailableError:
                continue
            for tab in tb.widgets():
                u = tab.url().toString()
                if u.startswith(("http://", "https://")):
                    self._prepare_tab(tab, u, push_live=True)
        message.info(
            f"qute-ublock: reloaded ({self._resource_count} resources, "
            f"{self._extra.rule_count} extended rules)"
        )


# ---------------------------------------------------------------------------
# Singleton bootstrap + qutebrowser :ublock-* commands
# ---------------------------------------------------------------------------

_coordinator: Optional[UBlockCoordinator] = None
_starting: bool = False
_commands_registered: bool = False


def _register_commands() -> None:
    global _commands_registered
    if _commands_registered:
        return
    _commands_registered = True

    @cmdutils.register(name="ublock-status")
    @cmdutils.argument("tab", value=cmdutils.Value.cur_tab)
    def ublock_status(tab) -> None:
        """Show qute-ublock blocking and cosmetic stats for the current tab."""
        if _coordinator is None:
            message.warning("qute-ublock: engine not started yet")
            return
        message.info(_coordinator.status_for_tab(tab))

    @cmdutils.register(name="ublock-panel")
    @cmdutils.argument("tab", value=cmdutils.Value.cur_tab)
    @cmdutils.argument("win_id", value=cmdutils.Value.win_id)
    def ublock_panel(tab, win_id: int) -> None:
        """Toggle the floating uBlock control panel for the current site/page."""
        if _coordinator is None:
            message.warning("qute-ublock: engine not started yet")
            return
        _coordinator.toggle_panel(tab, win_id)

    @cmdutils.register(name="ublock-toggle")
    @cmdutils.argument("tab", value=cmdutils.Value.cur_tab)
    def ublock_toggle(tab) -> None:
        """Toggle qute-ublock on/off for the current domain (persisted)."""
        if _coordinator is None:
            message.warning("qute-ublock: engine not started yet")
            return
        _coordinator.toggle_host(tab)

    @cmdutils.register(name="ublock-toggle-page")
    @cmdutils.argument("tab", value=cmdutils.Value.cur_tab)
    def ublock_toggle_page(tab) -> None:
        """Toggle qute-ublock on/off for the current exact page URL (persisted)."""
        if _coordinator is None:
            message.warning("qute-ublock: engine not started yet")
            return
        _coordinator.toggle_page(tab)

    @cmdutils.register(name="ublock-cosmetic-toggle")
    @cmdutils.argument("tab", value=cmdutils.Value.cur_tab)
    def ublock_cosmetic_toggle(tab) -> None:
        """Toggle cosmetic filtering on/off on the current tab without reloading."""
        if _coordinator is None:
            return
        _coordinator.toggle_cosmetic_tab(tab)

    @cmdutils.register(name="ublock-zap")
    @cmdutils.argument("tab", value=cmdutils.Value.cur_tab)
    def ublock_zap(tab) -> None:
        """Start the interactive uBlock-style Element Zapper on the current tab."""
        if _coordinator is None:
            return
        _coordinator.start_zapper(tab)

    @cmdutils.register(name="ublock-reload")
    def ublock_reload() -> None:
        """Reload qute-ublock resources and extended filter cache."""
        if _coordinator is None:
            message.warning("qute-ublock: engine not started yet")
            return
        _coordinator.reload_all()


def apply() -> None:
    """Entry point called from qutebrowser's config.py.

    config.py executes before QCoreApplication exists and inside a sys.modules
    snapshot that discards newly imported modules on exit. Deferring to a
    zero-timer runs _start() after loader.load_components() has initialized
    the real braveadblock module, and storing the coordinator on braveadblock
    keeps :config-source reloads idempotent.
    """
    global _starting
    if not _starting:
        _starting = True
        QTimer.singleShot(0, _start)


def _start() -> None:
    global _coordinator, _starting
    _starting = False
    _bind_qutebrowser_modules()
    existing = getattr(braveadblock, "_qute_ubo_coordinator", None)
    if existing is not None:
        _coordinator = existing
        _coordinator.reload_all()
        return
    if _coordinator is None:
        try:
            _register_commands()
            _coordinator = UBlockCoordinator()
            braveadblock._qute_ubo_coordinator = _coordinator
        except Exception:
            log.misc.exception("qute-ublock: could not start")
