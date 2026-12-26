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
import os
import runpy

from PyQt6.QtCore import QFileSystemWatcher, QObject, Qt, QTimer
from PyQt6.QtWidgets import QApplication

from qutebrowser.utils import log

STAMP = os.path.expanduser("~/.cache/wal/rice-stamp")
COLORS = os.path.expanduser("~/.config/qutebrowser/ricecolors.py")

# sites that get forced dark mode while the rice is dark
DARKMODE_PATTERNS = ("qute://*", "www.w3schools.com")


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

    def _apply(self):
        # the watch is dropped if the file was replaced rather than rewritten
        if STAMP not in self._watcher.files():
            self._watcher.addPath(STAMP)
        try:
            self._apply_palette()
            self._apply_mode()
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
        for pattern in DARKMODE_PATTERNS:
            config.instance.set_obj("colors.webpage.darkmode.enabled", mode == "dark",
                                    pattern=urlmatch.UrlPattern(pattern))
        self._ricecdp.apply()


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
