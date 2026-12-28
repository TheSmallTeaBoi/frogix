"""qute-darkreader coordinator: live pywal syncing, async CSS cache, commands.

Architecture
------------
1. **Profile-level DocumentCreation script (zero flash, zero per-nav churn)**:
   Installs one compiled ``QWebEngineScript`` on ``default_profile`` and
   ``private_profile`` at ``DocumentCreation`` in ``ApplicationWorld`` (with
   ``runsOnSubFrames=True``). Every new tab, middle-clicked link, and iframe
   gets the pywal CSS variables and base canvas before first paint.
2. **Instant live palette updates (<1 ms)**:
   Watches ``~/.cache/wal/rice-stamp`` and ``~/.config/rice/mode``. On a
   wallpaper switch in the same dark/light mode, pushes only the updated
   ``:root { --fq-*: ... }`` string to open tabs — zero stylesheet re-parsing,
   zero reload, synced with Vitrina's ThemeWave.
3. **Non-blocking cross-origin CSS compiler + LRU cache**:
   Exposes ``darkreader`` on each page's shared ``QWebChannel`` (coexisting
   cleanly with ``qute-ublock``). Cache hits return compiled palette-variable
   CSS synchronously in ~0.05 ms; cache misses fetch asynchronously via
   ``QNetworkAccessManager`` and compile on a background worker thread so
   qutebrowser's GUI thread never stalls.
4. **Commands & HUD panel**:
   ``:darkreader-panel``, ``:darkreader-toggle``, ``:darkreader-global-toggle``,
   ``:darkreader-mode``, ``:darkreader-accent``, ``:darkreader-status``,
   ``:darkreader-reload``.
"""

from __future__ import annotations

import json
import os
import pathlib
from concurrent.futures import ThreadPoolExecutor
from typing import Any, Optional
from urllib.parse import urlsplit

from PyQt6.QtCore import QFileSystemWatcher, QObject, Qt, QTimer, QUrl, pyqtSignal, pyqtSlot
from PyQt6.QtNetwork import QNetworkAccessManager, QNetworkReply, QNetworkRequest
from PyQt6.QtWebChannel import QWebChannel
from PyQt6.QtWebEngineCore import QWebEngineScript

from . import css_engine, palette, panel

STAMP_PATH = os.path.expanduser("~/.cache/wal/rice-stamp")
_RUNTIME_JS_PATH = pathlib.Path(__file__).with_name("runtime.js")
_SCRIPT_NAME = "_qute_frogix_darkreader"

# Populated lazily in _start() after config.py finishes (same pattern as qute-ublock)
cmdutils: Any = None
config: Any = None
message: Any = None
log: Any = None
objreg: Any = None
standarddir: Any = None
usertypes: Any = None
webenginesettings: Any = None


def _bind_qutebrowser_modules() -> None:
    global cmdutils, config, message, log, objreg, standarddir, usertypes, webenginesettings
    from qutebrowser.api import cmdutils as _cmdutils
    from qutebrowser.api import config as _config
    from qutebrowser.api import message as _message
    from qutebrowser.browser.webengine import webenginesettings as _wes
    from qutebrowser.utils import log as _log
    from qutebrowser.utils import objreg as _objreg
    from qutebrowser.utils import standarddir as _standarddir
    from qutebrowser.utils import usertypes as _usertypes

    cmdutils = _cmdutils
    config = _config
    message = _message
    log = _log
    objreg = _objreg
    standarddir = _standarddir
    usertypes = _usertypes
    webenginesettings = _wes


class _DarkReaderBridge(QObject):
    """Exposed to ApplicationWorld via shared QWebChannel as ``darkreader``."""

    def __init__(self, coordinator: "DarkReaderCoordinator", parent=None) -> None:
        super().__init__(parent)
        self._coord = coordinator

    @pyqtSlot(str, str, str, str, result="QVariantMap")
    def requestCss(self, req_key: str, css_url: str, rice_mode: str, page_host: str) -> dict[str, Any]:
        return self._coord.handle_css_request(req_key, css_url, rice_mode, page_host)


class DarkReaderCoordinator(QObject):
    """Singleton coordinator for qute-darkreader."""

    # Marshals background ThreadPoolExecutor CSS compilation back onto the GUI thread
    # (QTimer.singleShot from a non-Qt Python thread has no event loop and silently drops).
    _css_compiled = pyqtSignal(object, str, str)

    def __init__(self, default_mode: str = "dynamic", default_accent: bool = True, parent=None) -> None:
        super().__init__(parent)
        self._css_compiled.connect(self._on_css_compiled, Qt.ConnectionType.QueuedConnection)
        self._runtime_template = _RUNTIME_JS_PATH.read_text(encoding="utf-8")
        self._state_path = pathlib.Path(standarddir.data()) / "darkreader-state.json"
        cache_dir = pathlib.Path(standarddir.cache()) / "darkreader-css-cache"
        self._css_cache = css_engine.CompiledCssCache(cache_dir)

        self._global_enabled: bool = True
        self._default_mode: str = default_mode if default_mode in ("dynamic", "filter") else "dynamic"
        self._default_accent: bool = bool(default_accent)
        self._sites: dict[str, dict[str, Any]] = {}
        self._load_state()

        self._palette: palette.PaletteSnapshot = palette.load_palette(config)
        self._active_panel: Optional[panel.DarkReaderPanel] = None
        self._bridge = _DarkReaderBridge(self, parent=self)

        # Async cross-origin CSS fetching + background compilation
        self._nam = QNetworkAccessManager(self)
        self._pool = ThreadPoolExecutor(max_workers=2, thread_name_prefix="qute-dr")
        # key=(css_url, rice_mode) -> list[(req_key, page_host)]
        self._inflight: dict[tuple[str, str], list[tuple[str, str]]] = {}

        # Tab/window hooks (solely to ensure QWebChannel has `darkreader` registered)
        self._hooked_tabs: set[int] = set()
        self._hooked_windows: set[int] = set()

        # Live rice-stamp watcher (set-wal writes colors.json first and stamps
        # rice-stamp last, so a short 15 ms debounce reacts ahead of ThemeWave
        # without premature triggers from intermediate file copies).
        self._debounce = QTimer(self)
        self._debounce.setSingleShot(True)
        self._debounce.setInterval(15)
        self._debounce.timeout.connect(self._on_palette_changed)

        self._watcher = QFileSystemWatcher(self)
        self._ensure_watches()
        self._watcher.fileChanged.connect(lambda _p: self._debounce.start())

        self._install_profile_scripts()
        self._hook_all_windows()
        self._push_config_to_all_tabs()

        self._win_timer = QTimer(self)
        self._win_timer.setInterval(2000)
        self._win_timer.timeout.connect(self._hook_all_windows)
        self._win_timer.start()

    # -----------------------------------------------------------------------
    # Persistence
    # -----------------------------------------------------------------------
    def _load_state(self) -> None:
        if not self._state_path.is_file():
            return
        try:
            data = json.loads(self._state_path.read_text(encoding="utf-8"))
            if isinstance(data.get("global_enabled"), bool):
                self._global_enabled = data["global_enabled"]
            if data.get("default_mode") in ("dynamic", "filter"):
                self._default_mode = data["default_mode"]
            if isinstance(data.get("default_accent"), bool):
                self._default_accent = data["default_accent"]
            raw_sites = data.get("sites")
            if isinstance(raw_sites, dict):
                self._sites = {
                    str(k).lower(): v for k, v in raw_sites.items() if isinstance(v, dict)
                }
        except Exception:
            pass

    def _save_state(self) -> None:
        try:
            # Drop empty site entries
            cleaned = {k: v for k, v in self._sites.items() if v}
            self._sites = cleaned
            tmp = self._state_path.with_suffix(".tmp")
            tmp.write_text(
                json.dumps(
                    {
                        "global_enabled": self._global_enabled,
                        "default_mode": self._default_mode,
                        "default_accent": self._default_accent,
                        "sites": dict(sorted(self._sites.items())),
                    },
                    indent=2,
                ),
                encoding="utf-8",
            )
            tmp.replace(self._state_path)
        except OSError:
            log.misc.exception("qute-darkreader: failed saving state")

    # -----------------------------------------------------------------------
    # Effective configuration queries
    # -----------------------------------------------------------------------
    @property
    def current_palette(self) -> palette.PaletteSnapshot:
        return self._palette

    @property
    def global_enabled(self) -> bool:
        return self._global_enabled

    def effective_for_host(self, host: str) -> dict[str, Any]:
        h = (host or "").lower()
        site = self._sites.get(h, {})
        enabled = site.get("enabled", self._global_enabled)
        mode = site.get("mode", self._default_mode)
        accent = site.get("accent", self._default_accent)
        return {
            "host": h,
            "enabled": bool(enabled),
            "site_override": "enabled" in site,
            "mode": mode,
            "mode_override": "mode" in site,
            "accent": bool(accent),
            "accent_override": "accent" in site,
            "rice_mode": self._palette.mode,
        }

    def _build_init_payload(self) -> dict[str, Any]:
        return {
            "globalEnabled": self._global_enabled,
            "defaultMode": self._default_mode,
            "defaultAccent": self._default_accent,
            "riceMode": self._palette.mode,
            "varsCssAccent": self._palette.vars_css(accent_tint=True),
            "varsCssNeutral": self._palette.vars_css(accent_tint=False),
            "filterMatrix": self._palette.filter_matrix(),
            "sites": self._sites,
        }

    # -----------------------------------------------------------------------
    # Profile-level script & live tab updates
    # -----------------------------------------------------------------------
    def _install_profile_scripts(self) -> None:
        payload_json = json.dumps(self._build_init_payload(), separators=(",", ":"))
        code = self._runtime_template.replace("__INIT_JSON__", payload_json)
        for profile in (webenginesettings.default_profile, webenginesettings.private_profile):
            if profile is None:
                continue
            scripts = profile.scripts()
            for existing in scripts.find(_SCRIPT_NAME):
                scripts.remove(existing)
            sc = QWebEngineScript()
            sc.setName(_SCRIPT_NAME)
            sc.setSourceCode(code)
            sc.setInjectionPoint(QWebEngineScript.InjectionPoint.DocumentCreation)
            sc.setWorldId(QWebEngineScript.ScriptWorldId.ApplicationWorld)
            sc.setRunsOnSubFrames(True)
            scripts.insert(sc)

    def _iter_web_tabs(self):
        for win_id in list(objreg.window_registry):
            try:
                tb = objreg.get("tabbed-browser", scope="window", window=win_id)
            except objreg.RegistryUnavailableError:
                continue
            for tab in tb.widgets():
                if tab.url().scheme() in ("http", "https", "file"):
                    yield tab

    def _iter_web_tabs_prioritized(self):
        """Return (active_tabs, background_tabs) so visible tabs update first."""
        active = []
        background = []
        for win_id in list(objreg.window_registry):
            try:
                tb = objreg.get("tabbed-browser", scope="window", window=win_id)
            except objreg.RegistryUnavailableError:
                continue
            cur = tb.widget.currentWidget()
            for tab in tb.widgets():
                if tab.url().scheme() not in ("http", "https", "file"):
                    continue
                if tab is cur:
                    active.append(tab)
                else:
                    background.append(tab)
        return active, background

    def _palette_update_js(self) -> str:
        p = self._palette
        return (
            "window.__quteDrUpdatePalette && window.__quteDrUpdatePalette("
            f"{json.dumps(p.vars_css(True))},"
            f"{json.dumps(p.vars_css(False))},"
            f"{json.dumps(p.filter_matrix())},"
            f"{json.dumps(p.mode)});"
        )

    def _push_palette_to_all_tabs(self) -> None:
        js = self._palette_update_js()
        active, background = self._iter_web_tabs_prioritized()
        for tab in active:
            try:
                tab.run_js_async(js, world=usertypes.JsWorld.application)
            except Exception:
                pass
        if background:
            def _push_bg():
                bg_js = self._palette_update_js()
                for tab in background:
                    try:
                        tab.run_js_async(bg_js, world=usertypes.JsWorld.application)
                    except Exception:
                        pass
            QTimer.singleShot(120, _push_bg)

    def _push_config_to_all_tabs(self) -> None:
        payload_json = json.dumps(self._build_init_payload(), separators=(",", ":"))
        js = (
            "if(window.__quteDrApplyConfig){"
            f"window.__quteDrApplyConfig({payload_json});"
            "}else{"
            f"{self._runtime_template.replace('__INIT_JSON__', payload_json)}"
            "}"
        )
        for tab in self._iter_web_tabs():
            try:
                tab.run_js_async(js, world=usertypes.JsWorld.application)
            except Exception:
                pass

    def _sync_after_config_change(self, target_tab=None) -> None:
        self._save_state()
        self._install_profile_scripts()
        payload_json = json.dumps(self._build_init_payload(), separators=(",", ":"))
        js = (
            "if(window.__quteDrApplyConfig){"
            f"window.__quteDrApplyConfig({payload_json});"
            "}else{"
            f"{self._runtime_template.replace('__INIT_JSON__', payload_json)}"
            "}"
        )
        tabs = [target_tab] if target_tab is not None else list(self._iter_web_tabs())
        for tab in tabs:
            if tab is None or tab.url().scheme() not in ("http", "https", "file"):
                continue
            try:
                tab.run_js_async(js, world=usertypes.JsWorld.application)
            except Exception:
                pass

    # -----------------------------------------------------------------------
    # Live pywal file watching
    # -----------------------------------------------------------------------
    def _ensure_watches(self) -> None:
        if os.path.exists(STAMP_PATH) and STAMP_PATH not in self._watcher.files():
            self._watcher.addPath(STAMP_PATH)

    def _on_palette_changed(self) -> None:
        self._ensure_watches()
        new_pal = palette.load_palette(config)
        if new_pal.signature == self._palette.signature:
            return
        self._palette = new_pal
        # Push to active visible tab(s) immediately so the swap beats ThemeWave;
        # defer profile script re-registration and background tabs by 120 ms.
        self._push_palette_to_all_tabs()
        QTimer.singleShot(120, self._install_profile_scripts)

    # -----------------------------------------------------------------------
    # Shared QWebChannel wiring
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
            tb.new_tab.connect(lambda tab, _idx=-1: self._hook_tab(tab))
            for tab in tb.widgets():
                self._hook_tab(tab)

    def _hook_tab(self, tab) -> None:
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
        try:
            channel = page.webChannel()
            if channel is None:
                channel = QWebChannel(page)
                page.setWebChannel(channel, QWebEngineScript.ScriptWorldId.ApplicationWorld)
            channel.registerObject("darkreader", self._bridge)
            page._qute_dr_channel = channel
        except Exception:
            pass
        tab.destroyed.connect(lambda _obj=None, i=tid: self._hooked_tabs.discard(i))

    # -----------------------------------------------------------------------
    # Async cross-origin CSS compilation over QWebChannel
    # -----------------------------------------------------------------------
    def handle_css_request(
        self, req_key: str, css_url: str, rice_mode: str, page_host: str
    ) -> dict[str, Any]:
        if not css_url or not css_url.startswith(("http://", "https://")):
            return {"ready": True, "css": "", "imports": []}
        mode = "light" if rice_mode == "light" else "dark"

        hit = self._css_cache.get(css_url, mode)
        if hit is not None:
            return {"ready": True, "css": hit[0], "imports": hit[1]}

        key = (css_url, mode)
        waiters = self._inflight.get(key)
        if waiters is not None:
            waiters.append((req_key, page_host.lower()))
            return {"ready": False}

        self._inflight[key] = [(req_key, page_host.lower())]
        req = QNetworkRequest(QUrl(css_url))
        req.setRawHeader(b"Accept", b"text/css,*/*;q=0.1")
        try:
            ua = webenginesettings.default_profile.httpUserAgent()
            if ua:
                req.setRawHeader(b"User-Agent", ua.encode("utf-8"))
        except Exception:
            pass
        req.setAttribute(
            QNetworkRequest.Attribute.RedirectPolicyAttribute,
            QNetworkRequest.RedirectPolicy.NoLessSafeRedirectPolicy,
        )
        req.setTransferTimeout(8000)
        reply = self._nam.get(req)
        reply.finished.connect(lambda r=reply, u=css_url, m=mode: self._on_css_reply(r, u, m))
        return {"ready": False}

    def _on_css_reply(self, reply: QNetworkReply, css_url: str, mode: str) -> None:
        ok = reply.error() == QNetworkReply.NetworkError.NoError
        raw_bytes = bytes(reply.readAll()) if ok else b""
        reply.deleteLater()

        if not ok or not raw_bytes or len(raw_bytes) > css_engine.MAX_CSS_BYTES:
            self._finish_css_waiters(css_url, mode, "", [])
            return

        text = raw_bytes.decode("utf-8", errors="replace")
        # Small sheets compile in <1 ms inline; large sheets compile off the GUI thread
        if len(text) <= 32768:
            compiled, imports = css_engine.compile_css(text, mode, css_url)
            self._css_cache.put(css_url, mode, compiled, imports)
            self._finish_css_waiters(css_url, mode, compiled, imports)
        else:
            fut = self._pool.submit(css_engine.compile_css, text, mode, css_url)
            fut.add_done_callback(
                lambda f, u=css_url, m=mode: self._css_compiled.emit(f, u, m)
            )

    def _on_css_compiled(self, fut, css_url: str, mode: str) -> None:
        try:
            compiled, imports = fut.result()
        except Exception:
            self._finish_css_waiters(css_url, mode, "", [])
            return
        self._css_cache.put(css_url, mode, compiled, imports)
        self._finish_css_waiters(css_url, mode, compiled, imports)

    def _finish_css_waiters(
        self, css_url: str, mode: str, compiled: str, imports: list[str]
    ) -> None:
        waiters = self._inflight.pop((css_url, mode), ())
        if not waiters or (not compiled and not imports):
            return
        # Deliver to tabs matching the requesting page URLs
        by_host: dict[str, list[str]] = {}
        for req_key, page_host in waiters:
            by_host.setdefault(page_host, []).append(req_key)

        css_json = json.dumps(compiled)
        imp_json = json.dumps(imports)
        for tab in self._iter_web_tabs():
            host = self._tab_host(tab)
            req_keys = by_host.get(host)
            if not req_keys:
                continue
            for rk in req_keys:
                js = (
                    "window.__quteDrDeliverCss && "
                    f"window.__quteDrDeliverCss({json.dumps(rk)},{css_json},{imp_json});"
                )
                try:
                    tab.run_js_async(js, world=usertypes.JsWorld.application)
                except Exception:
                    pass

    # -----------------------------------------------------------------------
    # User actions (panel + :darkreader-* commands)
    # -----------------------------------------------------------------------
    def _tab_host(self, tab) -> str:
        try:
            return (urlsplit(tab.url().toString()).hostname or "").lower()
        except ValueError:
            return ""

    def toggle_host(self, tab) -> None:
        host = self._tab_host(tab)
        if not host:
            message.warning("qute-darkreader: no host on current tab")
            return
        eff = self.effective_for_host(host)
        want = not eff["enabled"]
        site = dict(self._sites.get(host, {}))
        if want == self._global_enabled:
            site.pop("enabled", None)
        else:
            site["enabled"] = want
        if site:
            self._sites[host] = site
        else:
            self._sites.pop(host, None)
        self._sync_after_config_change()
        message.info(f"qute-darkreader: {'ENABLED' if want else 'DISABLED'} on {host}")

    def toggle_global(self) -> None:
        self._global_enabled = not self._global_enabled
        self._sync_after_config_change()
        message.info(
            f"qute-darkreader: globally {'ENABLED' if self._global_enabled else 'DISABLED'}"
        )

    def cycle_mode(self, tab, explicit: Optional[str] = None, global_scope: bool = False) -> None:
        host = self._tab_host(tab) if tab is not None else ""
        if global_scope or not host:
            cur = self._default_mode
            nxt = explicit if explicit in ("dynamic", "filter") else ("filter" if cur == "dynamic" else "dynamic")
            self._default_mode = nxt
            self._sync_after_config_change()
            message.info(f"qute-darkreader: default engine -> {nxt}")
            return
        eff = self.effective_for_host(host)
        nxt = explicit if explicit in ("dynamic", "filter") else ("filter" if eff["mode"] == "dynamic" else "dynamic")
        site = dict(self._sites.get(host, {}))
        if nxt == self._default_mode:
            site.pop("mode", None)
        else:
            site["mode"] = nxt
        if site:
            self._sites[host] = site
        else:
            self._sites.pop(host, None)
        self._sync_after_config_change()
        message.info(f"qute-darkreader: {host} engine -> {nxt}")

    def toggle_accent(self, tab, global_scope: bool = False) -> None:
        host = self._tab_host(tab) if tab is not None else ""
        if global_scope or not host:
            self._default_accent = not self._default_accent
            self._sync_after_config_change()
            message.info(
                f"qute-darkreader: accent tint {'ON' if self._default_accent else 'OFF'} (global)"
            )
            return
        eff = self.effective_for_host(host)
        want = not eff["accent"]
        site = dict(self._sites.get(host, {}))
        if want == self._default_accent:
            site.pop("accent", None)
        else:
            site["accent"] = want
        if site:
            self._sites[host] = site
        else:
            self._sites.pop(host, None)
        self._sync_after_config_change()
        message.info(f"qute-darkreader: {host} accent tint -> {'ON' if want else 'OFF'}")

    def reload_all(self, clear_cache: bool = False) -> None:
        if clear_cache:
            self._css_cache.clear()
        self._palette = palette.load_palette(config)
        self._install_profile_scripts()
        self._push_config_to_all_tabs()
        message.info(
            f"qute-darkreader: reloaded ({self._palette.mode} mode, "
            f"bg {self._palette.roles['background']}, accent {self._palette.roles['accent']})"
        )

    def fetch_tab_stats(self, tab, cb) -> None:
        if tab is None or tab.url().scheme() not in ("http", "https", "file"):
            cb(None)
            return
        try:
            tab.run_js_async(
                "window.__quteDrStats ? window.__quteDrStats() : null",
                world=usertypes.JsWorld.application,
                callback=cb,
            )
        except Exception:
            cb(None)

    def show_status(self, tab) -> None:
        host = self._tab_host(tab)
        eff = self.effective_for_host(host)

        def _done(stats):
            state_txt = "ON" if eff["enabled"] else "OFF"
            base = (
                f"qute-darkreader [{host or 'page'}]: {state_txt} | "
                f"engine={eff['mode']} | rice={eff['rice_mode']} | "
                f"accent={'on' if eff['accent'] else 'off'}"
            )
            if isinstance(stats, dict):
                base += (
                    f" | sheets={stats.get('localSheets', 0)}+{stats.get('remoteSheets', 0)}cdn "
                    f"| inline={stats.get('inlineCount', 0)} | {stats.get('lastMs', 0)}ms"
                )
            message.info(base)

        self.fetch_tab_stats(tab, _done)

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
            message.warning("qute-darkreader: could not find window for panel")
            return
        p = panel.DarkReaderPanel(win, self, tab, config)
        self._active_panel = p
        p.destroyed.connect(lambda _obj=None: setattr(self, "_active_panel", None))


# ---------------------------------------------------------------------------
# Singleton bootstrap + :darkreader-* commands
# ---------------------------------------------------------------------------

_coordinator: Optional[DarkReaderCoordinator] = None
_starting: bool = False
_commands_registered: bool = False


def _register_commands() -> None:
    global _commands_registered
    if _commands_registered:
        return
    _commands_registered = True

    @cmdutils.register(name="darkreader-panel")
    @cmdutils.argument("tab", value=cmdutils.Value.cur_tab)
    @cmdutils.argument("win_id", value=cmdutils.Value.win_id)
    def darkreader_panel(tab, win_id: int) -> None:
        """Toggle the floating pywal website-themer panel for the current site."""
        if _coordinator is None:
            message.warning("qute-darkreader: engine not started yet")
            return
        _coordinator.toggle_panel(tab, win_id)

    @cmdutils.register(name="darkreader-toggle")
    @cmdutils.argument("tab", value=cmdutils.Value.cur_tab)
    def darkreader_toggle(tab) -> None:
        """Toggle pywal website theming on/off for the current domain (persisted)."""
        if _coordinator is None:
            message.warning("qute-darkreader: engine not started yet")
            return
        _coordinator.toggle_host(tab)

    @cmdutils.register(name="darkreader-global-toggle")
    def darkreader_global_toggle() -> None:
        """Toggle pywal website theming globally on/off (persisted)."""
        if _coordinator is None:
            message.warning("qute-darkreader: engine not started yet")
            return
        _coordinator.toggle_global()

    @cmdutils.register(name="darkreader-mode")
    @cmdutils.argument("tab", value=cmdutils.Value.cur_tab)
    def darkreader_mode(tab, mode: str = "") -> None:
        """Switch website theming engine (dynamic or filter) for the current site."""
        if _coordinator is None:
            message.warning("qute-darkreader: engine not started yet")
            return
        _coordinator.cycle_mode(tab, explicit=mode or None)

    @cmdutils.register(name="darkreader-accent")
    @cmdutils.argument("tab", value=cmdutils.Value.cur_tab)
    def darkreader_accent(tab) -> None:
        """Toggle pywal accent tinting on links/buttons for the current site."""
        if _coordinator is None:
            message.warning("qute-darkreader: engine not started yet")
            return
        _coordinator.toggle_accent(tab)

    @cmdutils.register(name="darkreader-status")
    @cmdutils.argument("tab", value=cmdutils.Value.cur_tab)
    def darkreader_status(tab) -> None:
        """Show qute-darkreader status and timing stats for the current tab."""
        if _coordinator is None:
            message.warning("qute-darkreader: engine not started yet")
            return
        _coordinator.show_status(tab)

    @cmdutils.register(name="darkreader-reload")
    def darkreader_reload() -> None:
        """Reload palette, clear compiled cross-origin CSS cache, and re-apply."""
        if _coordinator is None:
            message.warning("qute-darkreader: engine not started yet")
            return
        _coordinator.reload_all(clear_cache=True)


def apply(default_mode: str = "dynamic", default_accent: bool = True) -> None:
    """Entry point called from qutebrowser's config.py.

    Defers startup to a zero-timer so QCoreApplication and WebEngine profiles
    exist, and pins the singleton onto qutebrowser.utils.log so :config-source
    reloads remain idempotent (matching ricelive.py).
    """
    global _starting
    if not _starting:
        _starting = True
        QTimer.singleShot(0, lambda: _start(default_mode, default_accent))


def _start(default_mode: str, default_accent: bool) -> None:
    global _coordinator, _starting
    _starting = False
    _bind_qutebrowser_modules()
    existing = getattr(log, "_frogix_darkreader", None)
    if existing is not None:
        _coordinator = existing
        _coordinator.reload_all(clear_cache=False)
        return
    if _coordinator is None:
        try:
            _register_commands()
            _coordinator = DarkReaderCoordinator(
                default_mode=default_mode,
                default_accent=default_accent,
            )
            log._frogix_darkreader = _coordinator
        except Exception:
            log.misc.exception("qute-darkreader: could not start")
