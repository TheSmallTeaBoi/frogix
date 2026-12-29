"""Apply pywal palette and light/dark changes to a running qutebrowser.

set-wal used to run `qutebrowser :config-source`. That starts a second
interpreter just to deliver the message, then re-runs all of config.py on the
main thread: every setting signals a change even when its value is the same,
every keybinding is registered again, and qute-ublock reloads its resources
and re-injects its scripts into every tab.

Instead, set-wal writes STAMP once the palette is final. This module watches
it, sets only the options whose value differs, and restyles each widget once.
"""

import contextlib
import json
import os
import runpy

from PyQt6.QtCore import QFileSystemWatcher, QObject, Qt, QTimer
from PyQt6.QtWidgets import QApplication

from qutebrowser.utils import log

STAMP = os.path.expanduser("~/.cache/wal/rice-stamp")
QT6CT_DIR = os.path.expanduser("~/.config/qt6ct")
COLORS = os.path.expanduser("~/.config/qutebrowser/ricecolors.py")
QUTE_CSS = os.path.expanduser("~/.cache/wal/qute-internal.css")

# sites that get forced dark mode while the rice is dark
DARKMODE_PATTERNS = ("www.w3schools.com",)


class _Recorder:
    """Stands in for config.py's `c`, collecting assignments by option name."""

    def __init__(self, values, prefix=""):
        object.__setattr__(self, "_values", values)
        object.__setattr__(self, "_prefix", prefix)

    def __getattr__(self, name):
        return _Recorder(self._values, self._prefix + name + ".")

    def __setattr__(self, name, value):
        self._values[self._prefix + name] = value


@contextlib.contextmanager
def _single_restyle(changed):
    """Restyle each widget once after the block instead of once per option.

    Every stylesheet observer re-applies its whole stylesheet for each option
    it uses, so ~70 colours in a row block the UI for a quarter of a second.
    Observers are muted by hiding their option set, then refreshed.
    """
    from qutebrowser.config import stylesheet
    observers = [
        (obs, obs._options)
        for widget in QApplication.allWidgets()
        for obs in widget.findChildren(stylesheet._StyleSheetObserver,
                                       options=Qt.FindChildOption.FindDirectChildrenOnly)
    ]
    for obs, _options in observers:
        obs._options = frozenset()
    try:
        yield
    finally:
        for obs, options in observers:
            obs._options = options
            if options and not options.isdisjoint(changed):
                obs._obj.setStyleSheet(obs._get_stylesheet())


class _Live(QObject):

    def __init__(self, options, ricecdp):
        super().__init__()
        self._options = options
        self._ricecdp = ricecdp
        if not os.path.exists(STAMP):
            os.makedirs(os.path.dirname(STAMP), exist_ok=True)
            with open(STAMP, "w"):
                pass
        # one write arrives as several events (truncate, then write)
        self._debounce = QTimer(self)
        self._debounce.setSingleShot(True)
        self._debounce.setInterval(50)
        self._debounce.timeout.connect(self._apply)
        self._watcher = QFileSystemWatcher([STAMP], self)
        self._watcher.fileChanged.connect(lambda _path: self._debounce.start())
        # qt6ct injects ~/.cache/wal/qt-style.qss via qApp.setStyleSheet(),
        # which cascades onto qutebrowser's custom per-widget stylesheets
        # (breaking CompletionView columns, DownloadView BackgroundRole, and
        # StatusBar/TabBar geometry). Clearing qApp's stylesheet preserves
        # qt6ct's live QPalette (menus/dialogs) while letting qutebrowser own
        # all of its own chrome cleanly.
        if os.path.isdir(QT6CT_DIR):
            self._watcher.addPath(QT6CT_DIR)
            self._watcher.directoryChanged.connect(
                lambda _dir: QTimer.singleShot(50, self._clear_app_qss)
            )
        self._clear_app_qss()
        QTimer.singleShot(0, self._clear_app_qss)
        QTimer.singleShot(150, self._clear_app_qss)
        # Register initial qute://* stylesheet injection for startup & future tabs
        QTimer.singleShot(0, self._apply_qute_pages)

    def _clear_app_qss(self):
        app = QApplication.instance()
        if app is not None and app.styleSheet():
            app.setStyleSheet("")

    def _apply(self):
        # the watch is dropped if the file was replaced rather than rewritten
        if STAMP not in self._watcher.files():
            self._watcher.addPath(STAMP)
        try:
            self._clear_app_qss()
            QTimer.singleShot(150, self._clear_app_qss)
            self._apply_palette()
            self._apply_mode()
            self._apply_qute_pages()
            vitrina_ui = getattr(log, "_frogix_vitrina_ui", None)
            if vitrina_ui is not None:
                vitrina_ui.refresh()
        except Exception:
            log.config.exception("ricelive: could not apply the palette")

    def _apply_palette(self):
        from qutebrowser.config import config
        values = {}
        # run the file rather than import it, so a rebuild's version is picked up
        runpy.run_path(COLORS)["color"](_Recorder(values), self._options)
        changed = {name: value for name, value in values.items()
                   if config.instance.get_obj(name) != value}
        if not changed:
            return
        with _single_restyle(changed):
            for name, value in changed.items():
                config.instance.set_obj(name, value)

    def _apply_mode(self):
        from qutebrowser.config import config
        from qutebrowser.utils import urlmatch
        mode = self._ricecdp.current_mode()
        name = "colors.webpage.preferred_color_scheme"
        if config.instance.get_obj(name) == mode:
            return
        config.instance.set_obj(name, mode)
        # Skip Blink's forced darkmode when qute-darkreader owns webpage theming
        # so listed sites are never double-inverted.
        if getattr(log, "_frogix_darkreader", None) is None:
            for pattern in DARKMODE_PATTERNS:
                config.instance.set_obj("colors.webpage.darkmode.enabled", mode == "dark",
                                        pattern=urlmatch.UrlPattern(pattern))
        self._ricecdp.apply()

    def _apply_qute_pages(self):
        """Style future and already-open qute://* tabs with the pywal CSS."""
        if not os.path.exists(QUTE_CSS):
            return
        try:
            with open(QUTE_CSS) as f:
                css = f.read()
        except OSError:
            return
        from PyQt6.QtWebEngineCore import QWebEngineScript
        from qutebrowser.browser.webengine import webenginesettings
        from qutebrowser.utils import objreg

        js = (
            "(function(css){"
            "if(location.protocol!=='qute:')return;"
            "var s=document.getElementById('frogix-qute-live');"
            "if(!s){s=document.createElement('style');s.id='frogix-qute-live';"
            "(document.head||document.documentElement).appendChild(s);}"
            "s.textContent=css;"
            "})(" + json.dumps(css) + ");"
        )
        script_name = "frogix-qute-internal-css"
        for profile in (webenginesettings.default_profile,
                        webenginesettings.private_profile):
            if profile is None:
                continue
            scripts = profile.scripts()
            for existing in scripts.find(script_name):
                scripts.remove(existing)
            sc = QWebEngineScript()
            sc.setName(script_name)
            sc.setSourceCode(js)
            sc.setInjectionPoint(QWebEngineScript.InjectionPoint.DocumentReady)
            sc.setWorldId(QWebEngineScript.ScriptWorldId.ApplicationWorld)
            sc.setRunsOnSubFrames(True)
            scripts.insert(sc)

        for win_id in list(objreg.window_registry):
            try:
                tabbed = objreg.get("tabbed-browser", scope="window", window=win_id)
                for tab in tabbed.widgets():
                    if tab.url().scheme() == "qute":
                        tab.run_js_async(js)
            except Exception:
                continue


def start(options, ricecdp):
    """Called from config.py, before QCoreApplication exists, hence the timer.

    qutebrowser drops modules that config.py imported from sys.modules, so a
    manual :config-source imports this file anew. The instance lives on
    qutebrowser's own log module to stay a singleton across that.
    """
    def create():
        if getattr(log, "_frogix_ricelive", None) is None:
            log._frogix_ricelive = _Live(options, ricecdp)

    QTimer.singleShot(0, create)
