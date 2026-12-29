"""Vitrina-styled Qt chrome for qutebrowser.

Applies the frogix/Vitrina design language directly to qutebrowser's PyQt6
widgets (TabBar, CompletionView, StatusBar, DownloadView, MessageView,
KeyHintView, PromptContainer, and menus/tooltips/hints):

  - Soft rounded shapes sized from frogix.look, with no 1px outlines
  - Tonal surface hierarchy (sunken bar/popups, raised hover/cards, overlay HUDs)
  - A solid accent pill in the tab bar that slides smoothly between tabs with
    Vitrina's swell curve (and an optional periodic idle glint)
  - A unified floating Vitrina Launcher card for CompletionView: 28px rounded
    sunken panel with 20px margins, a live-synced 50px pill search header at
    the top, a sliding accent selection pill, bold/muted column hierarchy, and
    a thin 4px pill scrollbar
  - Floating Launcher-style cards for PromptContainer, KeyHintView, and
    MessageView, and rounded progress pills in DownloadView

Wired into config.py via vitrina_ui.start(look) and refreshed live from
ricelive.py whenever ~/.cache/wal/colors.json changes.
"""

from __future__ import annotations

import json
import math
import os
import re
import types
from typing import Any

from PyQt6.QtCore import (
    QEasingCurve,
    QEvent,
    QObject,
    QPoint,
    QPointF,
    QRect,
    QRectF,
    QSize,
    Qt,
    QTimer,
    QVariantAnimation,
)
from PyQt6.QtGui import (
    QAbstractTextDocumentLayout,
    QColor,
    QFont,
    QFontMetrics,
    QIcon,
    QLinearGradient,
    QPainter,
    QPainterPath,
    QPalette,
    QTransform,
)
from PyQt6.QtWidgets import (
    QGraphicsOpacityEffect,
    QLabel,
    QSizePolicy,
    QStyle,
    QStyledItemDelegate,
    QStyleOptionTab,
    QStyleOptionViewItem,
    QWidget,
)

from qutebrowser.completion import completiondelegate
from qutebrowser.completion.models import completionmodel
from qutebrowser.config import config
from qutebrowser.misc import objects
from qutebrowser.utils import log, objreg

PALETTE_PATH = os.path.expanduser("~/.cache/wal/colors.json")

_DEFAULT_PALETTE = {
    "background": "#10131a",
    "sunken": "#0c0e14",
    "raised": "#1d2029",
    "overlay": "#262a35",
    "border": "#363a47",
    "foreground": "#c6cad2",
    "subtle": "#8089b3",
    "faint": "#565f89",
    "accent": "#7aa2f7",
    "on_accent": "#10131a",
    "error": "#f7768e",
    "on_error": "#10131a",
    "warning": "#e0af68",
    "on_warning": "#10131a",
    "success": "#9ece6a",
    "on_success": "#10131a",
    "selection": "#364a82",
    "on_selection": "#c6cad2",
}

_DEFAULT_LOOK = {
    "radius_control": 14,
    "radius_card": 20,
    "radius_panel": 28,
    "gap": 6,
    "bar_height": 28,
    "reduce_motion": False,
    "idle_motion": True,
    "ui_font": "Nunito",
    "bold_font": "Nunito",
    "density": "compact",
}

# Unified Launcher card metrics (matching vitrina/Launcher.qml)
_LAUNCHER_MARGIN = 20
_LAUNCHER_SEARCH_H = 50
_LAUNCHER_GAP = 12


def _load_palette() -> dict[str, str]:
    pal = dict(_DEFAULT_PALETTE)
    try:
        with open(PALETTE_PATH) as f:
            special = json.load(f).get("special", {})
        for k, v in special.items():
            if isinstance(v, str) and v:
                pal[k] = v
    except OSError:
        pass
    except Exception:
        log.config.debug("vitrina_ui: failed to parse palette", exc_info=True)
    return pal


def _swell_curve() -> QEasingCurve:
    """Vitrina Motion.swell: [0.3, 1.3, 0.4, 1, 1, 1]."""
    curve = QEasingCurve(QEasingCurve.Type.BezierSpline)
    curve.addCubicBezierSegment(
        QPointF(0.3, 1.3), QPointF(0.4, 1.0), QPointF(1.0, 1.0)
    )
    return curve


def _color(pal: dict[str, str], key: str, fallback: str = "#7aa2f7") -> QColor:
    c = QColor(pal.get(key, fallback))
    return c if c.isValid() else QColor(fallback)


def _pill_radius(rect: QRectF, max_radius: float) -> float:
    return max(0.0, min(float(max_radius), rect.height() / 2.0, rect.width() / 2.0))


class _TabBarController(QObject):
    """Paints qutebrowser's TabBar as Vitrina pills with a sliding accent pill."""

    def __init__(self, bar, manager: _VitrinaManager) -> None:
        super().__init__(bar)
        self._bar = bar
        self._mgr = manager
        self._hover_idx: int = -1
        self._pill_rect = QRectF()
        self._glint_at: float = -1.0

        self._slide_anim = QVariantAnimation(self)
        self._slide_anim.setDuration(340)
        self._slide_anim.setEasingCurve(_swell_curve())
        self._slide_anim.valueChanged.connect(self._on_slide_step)

        self._glint_anim = QVariantAnimation(self)
        self._glint_anim.setDuration(1100)
        self._glint_anim.setStartValue(0.0)
        self._glint_anim.setEndValue(1.0)
        self._glint_anim.setEasingCurve(QEasingCurve.Type.InOutSine)
        self._glint_anim.valueChanged.connect(self._on_glint_step)
        self._glint_anim.finished.connect(self._on_glint_done)

        bar.setMouseTracking(True)
        bar.installEventFilter(self)
        bar.currentChanged.connect(self._on_current_changed)
        bar.tabMoved.connect(self._on_tab_moved)

        self._orig_paint = bar.paintEvent
        bar.paintEvent = types.MethodType(self._paint_tabbar, bar)

        QTimer.singleShot(0, self._snap_pill)

    def _inset_rect(self, raw: QRect) -> QRectF:
        r = QRectF(raw)
        if not r.isValid():
            return QRectF()
        if getattr(self._bar, "vertical", False):
            return r.adjusted(6.0, 2.0, -6.0, -2.0)
        return r.adjusted(3.0, 3.0, -3.0, -3.0)

    def _target_rect(self) -> QRectF:
        idx = self._bar.currentIndex()
        if idx < 0 or idx >= self._bar.count():
            return QRectF()
        return self._inset_rect(self._bar.tabRect(idx))

    def _snap_pill(self) -> None:
        self._slide_anim.stop()
        self._pill_rect = self._target_rect()
        self._bar.update()

    def _on_slide_step(self, value: Any) -> None:
        if isinstance(value, QRectF):
            self._pill_rect = value
            self._bar.update()

    def _on_glint_step(self, value: Any) -> None:
        self._glint_at = float(value)
        self._bar.update()

    def _on_glint_done(self) -> None:
        self._glint_at = -1.0
        self._bar.update()

    def trigger_glint(self) -> None:
        if (
            self._mgr.look["reduce_motion"]
            or not self._mgr.look["idle_motion"]
            or not self._bar.isVisible()
            or self._bar.count() == 0
        ):
            return
        self._glint_anim.stop()
        self._glint_anim.start()

    def _on_current_changed(self, _index: int) -> None:
        target = self._target_rect()
        if not target.isValid():
            self._pill_rect = QRectF()
            self._bar.update()
            return
        if (
            self._mgr.look["reduce_motion"]
            or not self._pill_rect.isValid()
            or not self._bar.isVisible()
            or getattr(self._bar, "drag_in_progress", False)
        ):
            self._snap_pill()
            return
        start = QRectF(self._pill_rect)
        if start == target:
            return
        self._slide_anim.stop()
        self._slide_anim.setStartValue(start)
        self._slide_anim.setEndValue(target)
        self._slide_anim.start()

    def _on_tab_moved(self, _from: int, _to: int) -> None:
        QTimer.singleShot(0, self._snap_pill)

    def eventFilter(self, obj: QObject, event: QEvent) -> bool:
        if obj is self._bar:
            etype = event.type()
            if etype == QEvent.Type.MouseMove:
                idx = self._bar.tabAt(event.position().toPoint())
                if idx != self._hover_idx:
                    self._hover_idx = idx
                    self._bar.update()
            elif etype == QEvent.Type.Leave:
                if self._hover_idx != -1:
                    self._hover_idx = -1
                    self._bar.update()
            elif etype in (QEvent.Type.Resize, QEvent.Type.Show):
                QTimer.singleShot(0, self._snap_pill)
        return super().eventFilter(obj, event)

    def _paint_tabbar(self, bar, event) -> None:
        p = QPainter(bar)
        p.setRenderHint(QPainter.RenderHint.Antialiasing, True)
        p.setRenderHint(QPainter.RenderHint.SmoothPixmapTransform, True)

        pal = self._mgr.palette
        ctrl_r = self._mgr.look["radius_control"]

        bg = _color(pal, "sunken")
        raised = _color(pal, "raised")
        overlay = _color(pal, "overlay")
        accent = _color(pal, "accent")
        on_accent = _color(pal, "on_accent")
        fg = _color(pal, "foreground")
        subtle = _color(pal, "subtle")

        p.fillRect(bar.rect(), bg)

        selected = bar.currentIndex()
        count = bar.count()

        # Pass 1: inactive / pinned / hovered pill backgrounds
        for idx in range(count):
            if idx == selected:
                continue
            raw = bar.tabRect(idx)
            if not raw.isValid() or not event.region().intersects(raw):
                continue
            pill = self._inset_rect(raw)
            pinned = bar._tab_pinned(idx)
            hovered = idx == self._hover_idx
            fill = None
            if pinned and hovered:
                fill = overlay
            elif pinned or hovered:
                fill = raised
            if fill is not None:
                rad = _pill_radius(pill, ctrl_r)
                p.setPen(Qt.PenStyle.NoPen)
                p.setBrush(fill)
                p.drawRoundedRect(pill, rad, rad)

        # Pass 2: sliding solid accent pill for the active tab
        if 0 <= selected < count:
            if (
                self._slide_anim.state() == QVariantAnimation.State.Running
                and self._pill_rect.isValid()
            ):
                pill = self._pill_rect
            else:
                pill = self._target_rect()
                self._pill_rect = pill
            if pill.isValid():
                rad = _pill_radius(pill, ctrl_r)
                path = QPainterPath()
                path.addRoundedRect(pill, rad, rad)
                p.setPen(Qt.PenStyle.NoPen)
                p.setBrush(accent)
                p.drawPath(path)

                if 0.0 <= self._glint_at <= 1.0:
                    p.save()
                    p.setClipPath(path)
                    gw = pill.width() * 0.55
                    gx = pill.left() + 2.0 + self._glint_at * max(
                        0.0, pill.width() - gw - 4.0
                    )
                    alpha = int(round(math.sin(self._glint_at * math.pi) * 105))
                    grad = QLinearGradient(gx, 0.0, gx + gw, 0.0)
                    grad.setColorAt(0.0, QColor(255, 255, 255, 0))
                    grad.setColorAt(0.5, QColor(255, 255, 255, alpha))
                    grad.setColorAt(1.0, QColor(255, 255, 255, 0))
                    p.fillRect(
                        QRectF(gx, pill.top(), gw, pill.height()), grad
                    )
                    p.restore()

        # Pass 3: tab icons, indicators, and labels
        base_font = bar.font()
        for idx in range(count):
            raw = bar.tabRect(idx)
            if not raw.isValid() or not event.region().intersects(raw):
                continue

            opt = QStyleOptionTab()
            bar.initStyleOption(opt, idx)
            layouts = bar._our_style._tab_layout(opt)
            if layouts is None:
                continue

            is_sel = idx == selected
            is_hov = idx == self._hover_idx

            ind_color = bar.tab_indicator_color(idx)
            if ind_color.isValid() and layouts.indicator.isValid():
                ir = QRectF(layouts.indicator)
                irad = min(ir.width(), ir.height()) / 2.0
                p.setPen(Qt.PenStyle.NoPen)
                p.setBrush(ind_color)
                p.drawRoundedRect(ir, irad, irad)

            if not opt.icon.isNull() and layouts.icon.isValid():
                mode = (
                    QIcon.Mode.Normal
                    if opt.state & QStyle.StateFlag.State_Enabled
                    else QIcon.Mode.Disabled
                )
                state = QIcon.State.On if is_sel else QIcon.State.Off
                pm = opt.icon.pixmap(opt.iconSize, mode, state)
                bar._our_style._base_style().drawItemPixmap(
                    p, layouts.icon, Qt.AlignmentFlag.AlignCenter, pm
                )

            font = QFont(base_font)
            if is_sel:
                font.setWeight(QFont.Weight.Bold)
                text_color = on_accent
            elif is_hov:
                font.setWeight(QFont.Weight.Medium)
                text_color = fg
            else:
                font.setWeight(QFont.Weight.Normal)
                text_color = subtle

            p.setFont(font)
            p.setPen(text_color)
            alignment = (
                int(config.cache["tabs.title.alignment"])
                | int(Qt.AlignmentFlag.AlignVCenter)
                | int(Qt.TextFlag.TextHideMnemonic)
            )
            p.drawText(layouts.text, alignment, opt.text)

        p.end()


def _drip_panel_path(card_w: float, card_h: float, radius: float, fillet: float, from_top: bool = False) -> QPainterPath:
    """Build Vitrina's BarPanel + Fillet silhouette connected to a bar edge.

    When from_top is False (bottom statusbar), the bottom edge joins flush with
    the bar via two concave quarter-circle fillets and the top corners are
    rounded. When from_top is True, it mirrors vertically to drip from a top bar.
    """
    r = max(0.0, min(radius, card_w / 2.0, card_h / 2.0))
    f = max(0.0, min(fillet, card_h - r))
    h = card_h

    path = QPainterPath()
    if f > 0.5:
        path.moveTo(0.0, h)
        # Bottom-left concave fillet: (0, h) -> (f, h - f)
        path.arcTo(QRectF(-f, h - 2.0 * f, 2.0 * f, 2.0 * f), 270.0, 90.0)
    else:
        path.moveTo(f, h)

    # Left side up to top-left convex corner
    path.lineTo(f, r)
    if r > 0.5:
        path.arcTo(QRectF(f, 0.0, 2.0 * r, 2.0 * r), 180.0, -90.0)

    # Top edge to top-right convex corner
    path.lineTo(f + card_w - r, 0.0)
    if r > 0.5:
        path.arcTo(QRectF(f + card_w - 2.0 * r, 0.0, 2.0 * r, 2.0 * r), 90.0, -90.0)

    # Right side down to bottom-right concave fillet
    if f > 0.5:
        path.lineTo(f + card_w, h - f)
        path.arcTo(QRectF(f + card_w, h - 2.0 * f, 2.0 * f, 2.0 * f), 180.0, 90.0)
    else:
        path.lineTo(f + card_w, h)

    path.closeSubpath()

    if from_top:
        path = QTransform().translate(0.0, h).scale(1.0, -1.0).map(path)
    return path


def _corner_drip_path(
    card_w: float,
    card_h: float,
    radius: float,
    fillet: float,
    from_top: bool = False,
) -> QPainterPath:
    """Left-anchored Vitrina panel: flat left edge, rounded outer-right, concave fillet on bar-right."""
    r = max(0.0, min(radius, card_w / 2.0, card_h / 2.0))
    f = max(0.0, min(fillet, card_h - r))
    h = card_h

    path = QPainterPath()
    path.moveTo(0.0, h)
    path.lineTo(0.0, 0.0)
    path.lineTo(card_w - r, 0.0)
    if r > 0.5:
        path.arcTo(QRectF(card_w - 2.0 * r, 0.0, 2.0 * r, 2.0 * r), 90.0, -90.0)
    if f > 0.5:
        path.lineTo(card_w, h - f)
        path.arcTo(QRectF(card_w, h - 2.0 * f, 2.0 * f, 2.0 * f), 180.0, 90.0)
    else:
        path.lineTo(card_w, h)
    path.closeSubpath()

    if from_top:
        path = QTransform().translate(0.0, h).scale(1.0, -1.0).map(path)
    return path


_KEYHINT_ROW_RE = re.compile(
    r"<tr><td>(.*?)</td><td[^>]*>(.*?)</td><td[^>]*>(.*?)</td></tr>",
    re.DOTALL,
)


class _KeyHintFrame(QWidget):
    """Vitrina backdrop for KeyHintView (drip with fillet when bar is visible, rounded card otherwise)."""

    def __init__(self, win, kh, manager: _VitrinaManager) -> None:
        super().__init__(win)
        self._kh = kh
        self._mgr = manager
        self._fillet: float = 0.0
        self._from_top: bool = False
        self._connected: bool = False
        self.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents, True)
        self.setFocusPolicy(Qt.FocusPolicy.NoFocus)
        self.hide()
        kh.installEventFilter(self)

        # Wrap KeyHintView.setText to format keybind rows in Vitrina style
        self._orig_set_text = kh.setText
        kh.setText = types.MethodType(self._set_styled_text, kh)

    def set_metrics(self, fillet: float, from_top: bool, connected: bool) -> None:
        self._fillet = max(0.0, float(fillet))
        self._from_top = bool(from_top)
        self._connected = bool(connected)

    def _set_styled_text(self, kh, text: str) -> None:
        rows = _KEYHINT_ROW_RE.findall(text)
        if not rows:
            self._orig_set_text(text)
            return
        pal = self._mgr.palette
        look = self._mgr.look
        ui_font = look["ui_font"]
        subtle = pal["subtle"]
        accent = pal["accent"]
        fg = pal["foreground"]
        raised = pal["raised"]

        parts = [
            f'<table cellspacing="0" cellpadding="0" style="font-family: \'{ui_font}\', sans-serif;">'
        ]
        for prefix, suffix, cmd in rows:
            key_html = ""
            if prefix:
                key_html += (
                    f'<span style="font-family: \'Maple Mono NF\', monospace; '
                    f'color: {subtle}; font-weight: 500;">{prefix}</span>'
                )
            key_html += (
                f'<span style="font-family: \'Maple Mono NF\', monospace; '
                f'color: {accent}; font-weight: 800;">{suffix}</span>'
            )
            parts.append(
                "<tr>"
                f'<td style="padding: 4px 16px 4px 0px; white-space: nowrap;">'
                f"{key_html}</td>"
                f'<td style="padding: 4px 0px 4px 0px; color: {fg}; font-weight: 500;">'
                f"{cmd}</td>"
                "</tr>"
            )
        parts.append("</table>")
        self._orig_set_text("".join(parts))

    def eventFilter(self, obj: QObject, event: QEvent) -> bool:
        if obj is self._kh and event.type() == QEvent.Type.Hide:
            self.hide()
        return super().eventFilter(obj, event)

    def paintEvent(self, _event) -> None:
        p = QPainter(self)
        p.setRenderHint(QPainter.RenderHint.Antialiasing, True)
        card_r = float(self._mgr.look["radius_card"])
        p.setPen(Qt.PenStyle.NoPen)
        p.setBrush(_color(self._mgr.palette, "sunken"))
        if self._connected:
            f = self._fillet
            card_w = max(0.0, float(self.width()) - f)
            path = _corner_drip_path(card_w, float(self.height()), card_r, f, from_top=self._from_top)
            p.drawPath(path)
        else:
            rect = QRectF(self.rect())
            rad = _pill_radius(rect, card_r)
            p.drawRoundedRect(rect, rad, rad)
        p.end()


class _LauncherFrame(QWidget):
    """Vitrina Launcher panel connected to StatusBar with concave Fillet joins.

    Paints the 28px rounded sunken panel with concave fillets flaring into the
    status bar (matching vitrina/BarPanel.qml + Fillet.qml) and a live-synced
    50px pill search header (mirroring StatusBar.cmd) above the completion rows.
    """

    def __init__(self, win, comp, manager: _VitrinaManager) -> None:
        super().__init__(win)
        self._win = win
        self._comp = comp
        self._mgr = manager
        self._caret_on = True
        self._fillet: float = 0.0
        self._from_top: bool = False

        self.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents, True)
        self.setFocusPolicy(Qt.FocusPolicy.NoFocus)
        self.hide()

        self._blink = QTimer(self)
        self._blink.setInterval(530)
        self._blink.timeout.connect(self._toggle_caret)

        self._cmd_hidden = False
        self._cmd_active = False
        cmd = getattr(getattr(win, "status", None), "cmd", None)
        if cmd is not None:
            cmd.textChanged.connect(self._on_cmd_activity)
            cmd.cursorPositionChanged.connect(self._on_cmd_activity)
            if hasattr(cmd, "show_cmd"):
                cmd.show_cmd.connect(self._on_show_cmd)
            if hasattr(cmd, "hide_cmd"):
                cmd.hide_cmd.connect(self._on_hide_cmd)

        status = getattr(win, "status", None)
        if status is not None:
            if hasattr(status, "resized"):
                status.resized.connect(lambda _r=None: self._cmd_active and not self._comp.isVisible() and self.sync_layout())
            if hasattr(status, "moved"):
                status.moved.connect(lambda _p=None: self._cmd_active and not self._comp.isVisible() and self.sync_layout())

        comp.installEventFilter(self)
        win.installEventFilter(self)

    def _on_show_cmd(self) -> None:
        self._cmd_active = True
        self._caret_on = True
        self._set_cmd_hidden(True)
        self._blink.start()
        QTimer.singleShot(0, self.sync_layout)

    def _on_hide_cmd(self) -> None:
        self._cmd_active = False
        if not self._comp.isVisible():
            self._blink.stop()
            self._set_cmd_hidden(False)
            self.hide()

    def _set_cmd_hidden(self, hidden: bool) -> None:
        if self._cmd_hidden == hidden:
            return
        self._cmd_hidden = hidden
        cmd = getattr(getattr(self._win, "status", None), "cmd", None)
        if cmd is None:
            return
        if hidden:
            eff = QGraphicsOpacityEffect(cmd)
            eff.setOpacity(0.0)
            cmd.setGraphicsEffect(eff)
        else:
            cmd.setGraphicsEffect(None)

    def set_drip_metrics(self, fillet: float, from_top: bool) -> None:
        self._fillet = max(0.0, float(fillet))
        self._from_top = bool(from_top)

    def sync_layout(self) -> None:
        """Keep the Launcher card anchored in command mode even when completions are empty."""
        if self._comp.isVisible():
            _floating_overlay_geometry(self._win, self._comp, False, 0)
            return
        if not self._cmd_active:
            self._blink.stop()
            self._set_cmd_hidden(False)
            self.hide()
            return

        win = self._win
        fillet = float(self._mgr.look.get("radius_panel", 28))
        fillet = min(fillet, max(0.0, (win.width() - 240) / 4.0))
        card_w = min(max(240, win.width() - int(2 * fillet) - 24), 860)
        bar_pad = 14
        card_h = bar_pad + _LAUNCHER_SEARCH_H + bar_pad
        from_top = str(config.val.statusbar.position) == "top"
        if not from_top:
            anchor = win.status.geometry().top() if win.status.isVisible() else win.height()
            card_top = max(24, anchor - card_h)
        else:
            anchor = win.status.geometry().bottom() if win.status.isVisible() else 0
            card_top = anchor

        f_int = int(round(fillet))
        card_left = (win.width() - card_w) // 2
        self.set_drip_metrics(f_int, from_top=from_top)
        self.setGeometry(QRect(card_left - f_int, card_top, card_w + 2 * f_int, card_h))
        self._set_cmd_hidden(True)
        self.show()
        self.raise_()
        self.update()

    def _toggle_caret(self) -> None:
        self._caret_on = not self._caret_on
        self.update()

    def _on_cmd_activity(self, *_args) -> None:
        self._caret_on = True
        if self.isVisible():
            self._blink.start()
            self.update()

    def eventFilter(self, obj: QObject, event: QEvent) -> bool:
        etype = event.type()
        if obj is self._comp:
            if etype == QEvent.Type.Hide:
                QTimer.singleShot(0, self.sync_layout)
            elif etype == QEvent.Type.Show:
                self._caret_on = True
                self._set_cmd_hidden(True)
                self._blink.start()
        elif obj is self._win and etype == QEvent.Type.Resize:
            if self._cmd_active and not self._comp.isVisible():
                QTimer.singleShot(0, self.sync_layout)
        return super().eventFilter(obj, event)

    def paintEvent(self, _event) -> None:
        p = QPainter(self)
        p.setRenderHint(QPainter.RenderHint.Antialiasing, True)

        pal = self._mgr.palette
        look = self._mgr.look
        panel_r = float(look["radius_panel"])
        ui_font = look["ui_font"]
        bold_font = look["bold_font"]

        sunken = _color(pal, "sunken")
        raised = _color(pal, "raised")
        fg = _color(pal, "foreground")
        subtle = _color(pal, "subtle")
        accent = _color(pal, "accent")

        # Connected Vitrina drip panel (with concave Fillet joins into the bar)
        f = self._fillet
        card_w = max(0.0, float(self.width()) - 2.0 * f)
        card_h = float(self.height())
        path = _drip_panel_path(card_w, card_h, panel_r, f, from_top=self._from_top)
        p.setPen(Qt.PenStyle.NoPen)
        p.setBrush(sunken)
        p.drawPath(path)

        # SearchBox pill anchored next to the bar so it never jumps as rows shrink:
        # at the bottom when rising from a bottom bar, at the top when dripping from a top bar.
        m = float(_LAUNCHER_MARGIN)
        bar_pad = 14.0
        if self._from_top:
            search_y = bar_pad
        else:
            search_y = max(bar_pad, card_h - bar_pad - float(_LAUNCHER_SEARCH_H))
        search_rect = QRectF(
            f + m, search_y, max(0.0, card_w - 2.0 * m), float(_LAUNCHER_SEARCH_H)
        )
        srad = search_rect.height() / 2.0
        p.setBrush(raised)
        p.drawRoundedRect(search_rect, srad, srad)

        cmd = getattr(getattr(self._win, "status", None), "cmd", None)
        raw_text = cmd.text() if cmd is not None else ""
        cursor_pos = cmd.cursorPosition() if cmd is not None else len(raw_text)

        # Prefix glyph in accent colour
        if raw_text.startswith(("/", "?")):
            glyph = "󰍉"
            display_text = raw_text[1:]
            cursor_in_display = max(0, cursor_pos - 1)
        elif raw_text.startswith(":"):
            glyph = "❯"
            display_text = raw_text[1:]
            cursor_in_display = max(0, cursor_pos - 1)
        else:
            glyph = "❯"
            display_text = raw_text
            cursor_in_display = cursor_pos

        icon_font = QFont("Maple Mono NF", 14)
        p.setFont(icon_font)
        p.setPen(accent)
        icon_rect = QRectF(search_rect.left() + 18.0, search_rect.top(), 24.0, search_rect.height())
        p.drawText(icon_rect, int(Qt.AlignmentFlag.AlignVCenter | Qt.AlignmentFlag.AlignCenter), glyph)

        # Right-side keyboard hint
        hint_font = QFont(ui_font, 9)
        p.setFont(hint_font)
        p.setPen(subtle)
        hint_text = "↑↓  ↵  esc"
        hint_w = QFontMetrics(hint_font).horizontalAdvance(hint_text) + 4
        hint_rect = QRectF(
            search_rect.right() - 20.0 - hint_w,
            search_rect.top(),
            hint_w,
            search_rect.height(),
        )
        p.drawText(hint_rect, int(Qt.AlignmentFlag.AlignVCenter | Qt.AlignmentFlag.AlignRight), hint_text)

        # Query text + blinking accent caret
        qfont = QFont(bold_font, 14)
        qfont.setWeight(QFont.Weight.Bold)
        p.setFont(qfont)
        fm = QFontMetrics(qfont)
        text_rect = QRectF(
            icon_rect.right() + 10.0,
            search_rect.top(),
            max(0.0, hint_rect.left() - icon_rect.right() - 22.0),
            search_rect.height(),
        )

        p.save()
        p.setClipRect(text_rect)
        if display_text:
            p.setPen(fg)
            p.drawText(text_rect, int(Qt.AlignmentFlag.AlignVCenter | Qt.AlignmentFlag.AlignLeft), display_text)
        else:
            p.setPen(subtle)
            p.drawText(text_rect, int(Qt.AlignmentFlag.AlignVCenter | Qt.AlignmentFlag.AlignLeft), "Command…")

        if self._caret_on:
            before = display_text[:cursor_in_display]
            cx = text_rect.left() + fm.horizontalAdvance(before) + 1.0
            ch = min(fm.height() + 2, search_rect.height() - 18.0)
            cy = search_rect.center().y() - ch / 2.0
            p.setPen(Qt.PenStyle.NoPen)
            p.setBrush(accent)
            p.drawRoundedRect(QRectF(cx, cy, 2.2, ch), 1.1, 1.1)
        p.restore()

        p.end()


class _CompletionSlideController(QObject):
    """Animates the selected row's accent pill in CompletionView like Launcher.qml."""

    def __init__(self, view, manager: _VitrinaManager) -> None:
        super().__init__(view)
        self._view = view
        self._mgr = manager
        self.pill_rect = QRectF()

        self._anim = QVariantAnimation(self)
        self._anim.setDuration(280)
        self._anim.setEasingCurve(_swell_curve())
        self._anim.valueChanged.connect(self._on_step)

        view.selection_changed.connect(self._on_selection_changed)
        view.verticalScrollBar().valueChanged.connect(self._snap)
        view.installEventFilter(self)

    def _pill_bounds(self, vrect: QRect) -> QRectF:
        pad_y = 3 if self._mgr.look["density"] == "roomy" else 2
        vp_w = self._view.viewport().width()
        # Leave clean breathing room on the right when scrollbar is visible
        right_gap = 10 if self._view.verticalScrollBar().isVisible() else 0
        return QRectF(
            0.0,
            float(vrect.top() + pad_y),
            float(max(0, vp_w - right_gap)),
            float(max(0, vrect.height() - 2 * pad_y)),
        )

    def target_rect(self) -> QRectF:
        sm = self._view.selectionModel()
        if sm is None:
            return QRectF()
        idx = sm.currentIndex()
        if not idx.isValid() or not idx.parent().isValid():
            return QRectF()
        vrect = self._view.visualRect(idx)
        if not vrect.isValid():
            return QRectF()
        return self._pill_bounds(vrect)

    def current_pill_rect(self) -> QRectF:
        if (
            self._anim.state() == QVariantAnimation.State.Running
            and self.pill_rect.isValid()
        ):
            return self.pill_rect
        target = self.target_rect()
        self.pill_rect = target
        return target

    def _snap(self, *_args) -> None:
        self._anim.stop()
        self.pill_rect = self.target_rect()
        self._view.viewport().update()

    def _on_step(self, value: Any) -> None:
        if isinstance(value, QRectF):
            self.pill_rect = value
            self._view.viewport().update()

    def _on_selection_changed(self, _text: str) -> None:
        target = self.target_rect()
        if not target.isValid():
            self._anim.stop()
            self.pill_rect = QRectF()
            self._view.viewport().update()
            return
        if (
            self._mgr.look["reduce_motion"]
            or not self.pill_rect.isValid()
            or not self._view.isVisible()
        ):
            self._snap()
            return
        if abs(target.top() - self.pill_rect.top()) > self._view.viewport().height():
            self._snap()
            return
        start = QRectF(self.pill_rect)
        if start == target:
            return
        self._anim.stop()
        self._anim.setStartValue(start)
        self._anim.setEndValue(target)
        self._anim.start()

    def eventFilter(self, obj: QObject, event: QEvent) -> bool:
        if obj is self._view and event.type() in (
            QEvent.Type.Show,
            QEvent.Type.Hide,
            QEvent.Type.Resize,
        ):
            if event.type() == QEvent.Type.Hide:
                self._anim.stop()
                self.pill_rect = QRectF()
            else:
                QTimer.singleShot(0, self._snap)
        return super().eventFilter(obj, event)


class _VitrinaCompletionDelegate(completiondelegate.CompletionItemDelegate):
    """Paints CompletionView rows in Vitrina Launcher style."""

    def __init__(
        self,
        view,
        manager: _VitrinaManager,
        slider: _CompletionSlideController,
    ) -> None:
        super().__init__(view)
        self._mgr = manager
        self._slider = slider

    def _draw_background(self) -> None:
        assert self._opt is not None
        assert self._painter is not None
        pal = self._mgr.palette
        rect = self._opt.rect

        p = self._painter
        p.save()
        p.setRenderHint(QPainter.RenderHint.Antialiasing, True)
        p.setClipRect(rect)

        sunken = _color(pal, "sunken")
        p.fillRect(rect, sunken)

        state = self._opt.state
        enabled = bool(state & QStyle.StateFlag.State_Enabled)
        selected = bool(state & QStyle.StateFlag.State_Selected)
        hovered = bool(state & QStyle.StateFlag.State_MouseOver)

        if enabled and hovered and not selected:
            hover_pill = self._slider._pill_bounds(rect)
            rad = _pill_radius(hover_pill, self._mgr.look["radius_control"])
            p.setPen(Qt.PenStyle.NoPen)
            p.setBrush(_color(pal, "raised"))
            p.drawRoundedRect(hover_pill, rad, rad)

        pill = self._slider.current_pill_rect()
        if pill.isValid() and pill.intersects(QRectF(rect)):
            rad = _pill_radius(pill, self._mgr.look["radius_control"])
            p.setPen(Qt.PenStyle.NoPen)
            p.setBrush(_color(pal, "accent"))
            p.drawRoundedRect(pill, rad, rad)

        p.restore()

    def _draw_focus_rect(self) -> None:
        return

    def _draw_textdoc(self, rect, col):
        """Launcher hierarchy: bold primary column, muted secondary columns."""
        assert self._painter is not None
        assert self._doc is not None
        assert self._opt is not None

        pal = self._mgr.palette
        clip = QRectF(0, 0, rect.width(), rect.height())
        self._painter.save()

        selected = bool(self._opt.state & QStyle.StateFlag.State_Selected)
        enabled = bool(self._opt.state & QStyle.StateFlag.State_Enabled)

        if selected:
            color = _color(pal, "on_accent")
            if col > 0:
                color.setAlpha(200)
        elif not enabled:
            color = _color(pal, "subtle")
        elif col == 0:
            color = _color(pal, "foreground")
        else:
            color = _color(pal, "subtle")

        if enabled and col == 0:
            f = QFont(self._opt.font)
            f.setWeight(QFont.Weight.Bold)
            self._doc.setDefaultFont(f)

        self._painter.setPen(color)
        ctx = QAbstractTextDocumentLayout.PaintContext()
        ctx.palette.setColor(QPalette.ColorRole.Text, color)
        if clip.isValid():
            self._painter.setClipRect(clip)
            ctx.clip = clip
        self._doc.documentLayout().draw(self._painter, ctx)
        self._painter.restore()

    def _draw_text(self, index) -> None:
        assert self._opt is not None
        orig_rect = self._opt.rect
        inset_left = 14 if index.column() == 0 else 4
        # Keep right-most column clear of the pill's curved right edge + scrollbar gap
        model = index.model()
        last_col = (model.columnCount(index.parent()) - 1) if model is not None else 2
        inset_right = -24 if index.column() == last_col else -8
        # Vertically center text inside the taller Vitrina row
        self._opt.rect = orig_rect.adjusted(inset_left, 5, inset_right, -1)
        try:
            super()._draw_text(index)
        finally:
            self._opt.rect = orig_rect

    def sizeHint(self, option: QStyleOptionViewItem, index) -> QSize:
        base = super().sizeHint(option, index)
        if not index.parent().isValid():
            return QSize(base.width(), base.height() + 8)
        extra_h = 16 if self._mgr.look["density"] == "roomy" else 13
        return QSize(base.width() + 14, base.height() + extra_h)


class _EdgeFadeOverlay(QWidget):
    """Soft gradient at the scrolling edge of CompletionView (top when inverted, bottom otherwise)."""

    def __init__(self, view, manager: _VitrinaManager) -> None:
        super().__init__(view.viewport())
        self._view = view
        self._mgr = manager
        self.at_top: bool = True
        self.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents, True)
        self.setFocusPolicy(Qt.FocusPolicy.NoFocus)
        view.viewport().installEventFilter(self)
        view.verticalScrollBar().valueChanged.connect(self._sync)
        view.verticalScrollBar().rangeChanged.connect(self._sync)
        QTimer.singleShot(0, self._sync)

    def _sync(self, *_args) -> None:
        vp = self._view.viewport()
        sb = self._view.verticalScrollBar()
        self.at_top = str(config.val.statusbar.position) != "top"
        if self.at_top:
            show = sb.maximum() > 0 and sb.value() > 2
            y = 0
        else:
            show = sb.maximum() > 0 and sb.value() < sb.maximum() - 2
            y = max(0, vp.height() - min(28, vp.height()))
        if show:
            h = min(28, vp.height())
            self.setGeometry(0, y, vp.width(), h)
            self.show()
            self.raise_()
            self.update()
        else:
            self.hide()

    def eventFilter(self, obj: QObject, event: QEvent) -> bool:
        if obj is self._view.viewport() and event.type() in (
            QEvent.Type.Resize,
            QEvent.Type.Show,
        ):
            QTimer.singleShot(0, self._sync)
        return super().eventFilter(obj, event)

    def paintEvent(self, _event) -> None:
        p = QPainter(self)
        bg = _color(self._mgr.palette, "sunken")
        clear = QColor(bg)
        clear.setAlpha(0)
        grad = QLinearGradient(0.0, 0.0, 0.0, float(self.height()))
        if self.at_top:
            grad.setColorAt(0.0, bg)
            grad.setColorAt(1.0, clear)
        else:
            grad.setColorAt(0.0, clear)
            grad.setColorAt(1.0, bg)
        p.fillRect(self.rect(), grad)
        p.end()


def _invert_completion_model(model: completionmodel.CompletionModel) -> None:
    """Invert a CompletionModel so the first option sits at the bottom right above the search pill."""
    if getattr(model, "_frogix_inverted", False):
        return
    model._frogix_inverted = True
    model._categories.reverse()

    orig_data = model.data
    orig_delete = model.delete_cur_item

    def _inv_data(self, index, role=Qt.ItemDataRole.DisplayRole):
        if role == Qt.ItemDataRole.DisplayRole and index.isValid() and index.parent().isValid():
            cat = self._cat_from_idx(index.parent())
            if cat is not None:
                src_row = cat.rowCount() - 1 - index.row()
                if 0 <= src_row < cat.rowCount():
                    return cat.data(cat.index(src_row, index.column()))
        return orig_data(index, role)

    def _inv_delete(self, index):
        parent = index.parent()
        cat = self._cat_from_idx(parent)
        if cat is not None:
            src_row = cat.rowCount() - 1 - index.row()
            if 0 <= src_row < cat.rowCount():
                return orig_delete(self.index(src_row, index.column(), parent))
        return orig_delete(index)

    model.data = types.MethodType(_inv_data, model)
    model.delete_cur_item = types.MethodType(_inv_delete, model)


def _wrap_completion_focus_command() -> None:
    """Invert Tab / Shift-Tab (and Ctrl-Tab) in completion-item-focus for bottom-up mode.

    qutebrowser's @cmdutils.register stores the unbound class method on
    objects.commands['completion-item-focus'].handler, bypassing instance
    overrides. Wrapping the command handler flips Tab/Shift-Tab while keeping
    Up/Down (--history) and PgUp/PgDown moving visually up/down.
    """
    cmd = objects.commands.get("completion-item-focus")
    if cmd is None or getattr(cmd.handler, "_frogix_inverted", False):
        return
    orig_handler = cmd.handler
    flip = {
        "next": "prev",
        "prev": "next",
        "next-category": "prev-category",
        "prev-category": "next-category",
    }

    def _handler(view, which, history=False):
        if str(config.val.statusbar.position) != "top" and not history:
            which = flip.get(which, which)
        return orig_handler(view, which, history=history)

    _handler._frogix_inverted = True
    cmd.handler = _handler


def _install_inverted_completion(comp) -> None:
    """Patch CompletionView to display and navigate bottom-up when statusbar is at the bottom."""
    _wrap_completion_focus_command()
    if getattr(comp, "_frogix_inverted_installed", False):
        return
    comp._frogix_inverted_installed = True

    orig_set_model = comp.set_model
    orig_set_pattern = comp.set_pattern

    def _is_bottom() -> bool:
        return str(config.val.statusbar.position) != "top"

    def _scroll_to_anchor() -> None:
        if _is_bottom():
            comp.scrollToBottom()

    def _set_model(self, model):
        if model is not None and _is_bottom() and isinstance(model, completionmodel.CompletionModel):
            _invert_completion_model(model)
        orig_set_model(model)
        if model is not None and _is_bottom():
            QTimer.singleShot(0, _scroll_to_anchor)

    def _set_pattern(self, pattern: str) -> None:
        orig_set_pattern(pattern)
        if _is_bottom():
            QTimer.singleShot(0, _scroll_to_anchor)

    comp.set_model = types.MethodType(_set_model, comp)
    comp.set_pattern = types.MethodType(_set_pattern, comp)


class _VitrinaDownloadDelegate(QStyledItemDelegate):
    """Paints DownloadView items as rounded Vitrina pills with clipped progress."""

    def __init__(self, view, manager: _VitrinaManager) -> None:
        super().__init__(view)
        self._mgr = manager

    def paint(self, painter: QPainter, option: QStyleOptionViewItem, index) -> None:
        painter.save()
        painter.setRenderHint(QPainter.RenderHint.Antialiasing, True)

        rect = QRectF(option.rect).adjusted(1.0, 2.0, -1.0, -2.0)
        rad = _pill_radius(rect, self._mgr.look["radius_control"])
        path = QPainterPath()
        path.addRoundedRect(rect, rad, rad)

        bg = index.data(Qt.ItemDataRole.BackgroundRole)
        if bg is None:
            bg = _color(self._mgr.palette, "raised")

        painter.setPen(Qt.PenStyle.NoPen)
        painter.setClipPath(path)
        painter.fillPath(path, bg)

        fg = index.data(Qt.ItemDataRole.ForegroundRole)
        if isinstance(fg, QColor):
            painter.setPen(fg)
        elif fg is not None and hasattr(fg, "color"):
            painter.setPen(fg.color())
        else:
            painter.setPen(_color(self._mgr.palette, "foreground"))

        text = str(index.data(Qt.ItemDataRole.DisplayRole) or "")
        text_rect = rect.adjusted(10.0, 0.0, -10.0, 0.0)
        painter.drawText(
            text_rect,
            int(Qt.AlignmentFlag.AlignVCenter | Qt.AlignmentFlag.AlignLeft),
            text,
        )
        painter.restore()

    def sizeHint(self, option: QStyleOptionViewItem, index) -> QSize:
        base = super().sizeHint(option, index)
        return QSize(base.width() + 20, max(base.height() + 8, 28))


class _MessageViewFilter(QObject):
    """Restyles each Message toast added to MessageView as a Vitrina pill."""

    def __init__(self, msg_view, manager: _VitrinaManager) -> None:
        super().__init__(msg_view)
        self._view = msg_view
        self._mgr = manager
        msg_view.installEventFilter(self)
        self.apply()

    def apply(self) -> None:
        gap = self._mgr.look["gap"]
        vbox = getattr(self._view, "_vbox", None)
        if vbox is not None:
            vbox.setContentsMargins(0, 0, 0, 0)
            vbox.setSpacing(gap)
        self._view.setStyleSheet("background: transparent;")
        for child in self._view.findChildren(QLabel):
            self._style_message(child)

    def _style_message(self, label: QLabel) -> None:
        level = getattr(label, "level", None)
        if level is None:
            return
        pal = self._mgr.palette
        name = getattr(level, "name", "info")
        if name == "error":
            bg, fg = pal["error"], pal["on_error"]
        elif name == "warning":
            bg, fg = pal["warning"], pal["on_warning"]
        else:
            bg, fg = pal["sunken"], pal["foreground"]
        rad = self._mgr.look["radius_control"]
        font_family = self._mgr.look["ui_font"]
        label.setStyleSheet(
            f"""
            QLabel {{
                background-color: {bg};
                color: {fg};
                font-family: "{font_family}", sans-serif;
                font-weight: 600;
                border: none;
                border-radius: {rad}px;
                padding: 10px 18px;
            }}
            """
        )

    def eventFilter(self, obj: QObject, event: QEvent) -> bool:
        if obj is self._view and event.type() == QEvent.Type.ChildAdded:
            child = event.child()
            if isinstance(child, QLabel):
                QTimer.singleShot(0, lambda c=child: self._style_message(c))
        return super().eventFilter(obj, event)


class _DripFrame(QWidget):
    """Vitrina BarPanel + Fillet silhouette drawn behind a connected overlay."""

    def __init__(self, win, target, manager: _VitrinaManager) -> None:
        super().__init__(win)
        self._target = target
        self._mgr = manager
        self._fillet: float = 0.0
        self._from_top: bool = False
        self.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents, True)
        self.setFocusPolicy(Qt.FocusPolicy.NoFocus)
        self.hide()
        target.installEventFilter(self)

    def set_drip_metrics(self, fillet: float, from_top: bool) -> None:
        self._fillet = max(0.0, float(fillet))
        self._from_top = bool(from_top)

    def eventFilter(self, obj: QObject, event: QEvent) -> bool:
        if obj is self._target and event.type() == QEvent.Type.Hide:
            self.hide()
        return super().eventFilter(obj, event)

    def paintEvent(self, _event) -> None:
        p = QPainter(self)
        p.setRenderHint(QPainter.RenderHint.Antialiasing, True)
        panel_r = float(self._mgr.look["radius_panel"])
        f = self._fillet
        card_w = max(0.0, float(self.width()) - 2.0 * f)
        path = _drip_panel_path(card_w, float(self.height()), panel_r, f, from_top=self._from_top)
        p.setPen(Qt.PenStyle.NoPen)
        p.setBrush(_color(self._mgr.palette, "sunken"))
        p.drawPath(path)
        p.end()


def _floating_overlay_geometry(win, widget, centered, padding) -> None:
    """Position bottom popups as floating, centered Vitrina Launcher cards."""
    if not widget.isVisible():
        return

    comp = getattr(win, "_completion", None)
    prompt = getattr(win, "_prompt_container", None)
    keyhint = getattr(win, "_keyhint", None)
    msgview = getattr(win, "_messageview", None)
    launcher_frame = getattr(win, "_frogix_launcher_frame", None)

    margin_x = 24
    lift = 14
    avail_w = max(240, win.width() - 2 * margin_x)
    height_padding = 24
    status_position = config.val.statusbar.position

    if widget is comp and launcher_frame is not None:
        fillet = float(getattr(launcher_frame._mgr, "look", {}).get("radius_panel", 28))
        # Ensure fillets fit comfortably inside the window
        fillet = min(fillet, max(0.0, (win.width() - 240) / 4.0))
        card_w = min(max(240, win.width() - int(2 * fillet) - 24), 860)
        bar_pad = 14
        search_band = bar_pad + _LAUNCHER_SEARCH_H + _LAUNCHER_GAP
        outer_pad = _LAUNCHER_MARGIN
        list_h = max(48, widget.sizeHint().height())

        from_top = status_position == "top"
        if not from_top:
            anchor = (
                win.status.geometry().top()
                if win.status.isVisible()
                else win.height()
            )
            max_card_h = max(search_band + outer_pad + 60, anchor - height_padding)
            card_h = min(max_card_h, outer_pad + list_h + search_band)
            card_top = anchor - card_h
            comp_top = card_top + outer_pad
        else:
            anchor = (
                win.status.geometry().bottom()
                if win.status.isVisible()
                else 0
            )
            max_card_h = max(
                search_band + outer_pad + 60, win.height() - height_padding - anchor
            )
            card_h = min(max_card_h, search_band + list_h + outer_pad)
            card_top = anchor
            comp_top = card_top + search_band

        f_int = int(round(fillet))
        card_left = (win.width() - card_w) // 2
        frame_rect = QRect(card_left - f_int, card_top, card_w + 2 * f_int, card_h)
        comp_rect = QRect(
            card_left + _LAUNCHER_MARGIN,
            comp_top,
            card_w - 2 * _LAUNCHER_MARGIN,
            max(0, card_h - search_band - outer_pad),
        )
        launcher_frame.set_drip_metrics(f_int, from_top=from_top)
        launcher_frame.setGeometry(frame_rect)
        launcher_frame.show()
        launcher_frame.raise_()
        widget.setGeometry(comp_rect)
        widget.raise_()
        if not from_top:
            sm = widget.selectionModel()
            if sm is None or not sm.hasSelection():
                QTimer.singleShot(0, widget.scrollToBottom)
        launcher_frame.update()
        return

    prompt_frame = getattr(win, "_frogix_prompt_frame", None)
    if widget is prompt and prompt_frame is not None:
        fillet = float(getattr(prompt_frame._mgr, "look", {}).get("radius_panel", 28))
        fillet = min(fillet, max(0.0, (win.width() - 240) / 4.0))
        size_hint = widget.sizeHint()
        card_w = min(max(size_hint.width(), 440), max(240, win.width() - int(2 * fillet) - 24), 680)
        card_h = size_hint.height()
        from_top = status_position == "top"
        if not from_top:
            anchor = win.status.geometry().top() if win.status.isVisible() else win.height()
            card_top = max(height_padding, anchor - card_h)
            card_h = anchor - card_top
        else:
            anchor = win.status.geometry().bottom() if win.status.isVisible() else 0
            card_top = anchor
            card_h = min(card_h, win.height() - height_padding - anchor)
        f_int = int(round(fillet))
        card_left = (win.width() - card_w) // 2
        prompt_frame.set_drip_metrics(f_int, from_top=from_top)
        prompt_frame.setGeometry(QRect(card_left - f_int, card_top, card_w + 2 * f_int, card_h))
        prompt_frame.show()
        prompt_frame.raise_()
        widget.setGeometry(QRect(card_left, card_top, card_w, card_h))
        widget.raise_()
        prompt_frame.update()
        return

    if widget is prompt:
        size_hint = widget.sizeHint()
        width = min(max(size_hint.width(), 440), avail_w, 680)
        height = size_hint.height()
        left = (win.width() - width) // 2
    elif widget is msgview:
        width = min(avail_w, 720)
        height = (
            widget.heightForWidth(width)
            if widget.hasHeightForWidth()
            else widget.sizeHint().height()
        )
        left = (win.width() - width) // 2
    elif widget is keyhint:
        kh_frame = getattr(win, "_frogix_keyhint_frame", None)
        size_hint = widget.sizeHint()
        from_top = status_position == "top"
        bar_visible = win.status.isVisible()
        if kh_frame is not None:
            if bar_visible:
                fillet = float(getattr(kh_frame._mgr, "look", {}).get("radius_card", 20))
                f_int = int(round(fillet))
                card_w = min(size_hint.width(), max(160, win.width() - f_int - 16))
                card_h = min(size_hint.height(), max(60, win.height() - height_padding))
                if not from_top:
                    anchor = win.status.geometry().top()
                    card_top = max(height_padding, anchor - card_h)
                    card_h = anchor - card_top
                else:
                    anchor = win.status.geometry().bottom()
                    card_top = anchor
                    card_h = min(card_h, win.height() - height_padding - anchor)
                kh_frame.set_metrics(f_int, from_top=from_top, connected=True)
                kh_frame.setGeometry(QRect(0, card_top, card_w + f_int, card_h))
                kh_frame.show()
                kh_frame.raise_()
                widget.setGeometry(QRect(0, card_top, card_w, card_h))
                widget.raise_()
                kh_frame.update()
            else:
                inset = 14
                card_w = min(size_hint.width(), max(160, win.width() - 2 * inset))
                card_h = min(size_hint.height(), max(60, win.height() - 2 * inset))
                card_top = inset if from_top else max(inset, win.height() - inset - card_h)
                kh_frame.set_metrics(0, from_top=from_top, connected=False)
                kh_frame.setGeometry(QRect(inset, card_top, card_w, card_h))
                kh_frame.show()
                kh_frame.raise_()
                widget.setGeometry(QRect(inset, card_top, card_w, card_h))
                widget.raise_()
                kh_frame.update()
            return
        width = min(size_hint.width(), win.width())
        height = size_hint.height()
        left = 0
        lift = 0
    else:
        if widget.sizePolicy().horizontalPolicy() == QSizePolicy.Policy.Expanding:
            width = win.width() - 2 * padding
            height = (
                widget.heightForWidth(width)
                if widget.hasHeightForWidth()
                else widget.sizeHint().height()
            )
            left = padding
        else:
            size_hint = widget.sizeHint()
            width = min(size_hint.width(), win.width() - 2 * padding)
            height = size_hint.height()
            left = (win.width() - width) // 2 if centered else 0

    if status_position == "bottom":
        anchor = (
            win.status.geometry().top() - lift
            if win.status.isVisible()
            else win.height() - lift
        )
        top = max(height_padding, anchor - height)
        rect = QRect(QPoint(left, top), QPoint(left + width, anchor))
    elif status_position == "top":
        anchor = (
            win.status.geometry().bottom() + lift
            if win.status.isVisible()
            else lift
        )
        bottom = min(win.height() - height_padding, anchor + height)
        rect = QRect(QPoint(left, anchor), QPoint(left + width, bottom))
    else:
        return

    if rect.isValid():
        widget.setGeometry(rect)


class _VitrinaManager(QObject):
    """Coordinates Vitrina chrome across all qutebrowser windows."""

    def __init__(self, look: dict[str, Any]) -> None:
        super().__init__()
        self.look = dict(_DEFAULT_LOOK)
        self.look.update(look)
        self.palette = _load_palette()
        self._windows: dict[int, dict[str, Any]] = {}

        # Shared 12s Vitrina idle beat (matches Motion.qml)
        self._beat_timer = QTimer(self)
        self._beat_timer.setInterval(12000)
        self._beat_timer.timeout.connect(self._on_beat)
        if self.look["idle_motion"] and not self.look["reduce_motion"]:
            self._beat_timer.start()

        # Re-apply Vitrina QSS after runtime :set changes to chrome options
        self._reapply_timer = QTimer(self)
        self._reapply_timer.setSingleShot(True)
        self._reapply_timer.setInterval(20)
        self._reapply_timer.timeout.connect(self.refresh)
        try:
            config.instance.changed.connect(self._on_config_changed)
        except Exception:
            pass

        try:
            objects.qapp.new_window.connect(self._on_new_window)
        except Exception:
            log.config.debug("vitrina_ui: could not connect new_window", exc_info=True)

        for win in list(objreg.window_registry.values()):
            self._attach_window(win)

    def _on_config_changed(self, option: str) -> None:
        if option.startswith(
            (
                "statusbar.",
                "completion.",
                "downloads.",
                "keyhint.",
                "prompt.",
                "hints.",
                "fonts.",
            )
        ):
            self._reapply_timer.start()

    def _on_beat(self) -> None:
        for state in list(self._windows.values()):
            ctrl = state.get("tab_ctrl")
            if ctrl is not None:
                try:
                    ctrl.trigger_glint()
                except RuntimeError:
                    pass

    def _on_new_window(self, win) -> None:
        QTimer.singleShot(0, lambda w=win: self._attach_window(w))

    def _attach_window(self, win) -> None:
        win_id = getattr(win, "win_id", None)
        if win_id is None or win_id in self._windows:
            return

        state: dict[str, Any] = {"win": win}

        try:
            win._update_overlay_geometry = types.MethodType(
                _floating_overlay_geometry, win
            )
        except Exception:
            log.config.debug("vitrina_ui: overlay geometry patch failed", exc_info=True)

        try:
            bar = win.tabbed_browser.widget.tab_bar()
            state["tab_ctrl"] = _TabBarController(bar, self)
        except Exception:
            log.config.debug("vitrina_ui: tabbar attach failed", exc_info=True)

        try:
            comp = getattr(win, "_completion", None)
            if comp is not None:
                comp.setMouseTracking(True)
                comp.viewport().setMouseTracking(True)
                comp.setAlternatingRowColors(False)
                comp.setAutoFillBackground(False)
                frame = _LauncherFrame(win, comp, self)
                win._frogix_launcher_frame = frame
                slider = _CompletionSlideController(comp, self)
                delegate = _VitrinaCompletionDelegate(comp, self, slider)
                comp._delegate = delegate
                comp.setItemDelegate(delegate)
                _install_inverted_completion(comp)
                fade = _EdgeFadeOverlay(comp, self)
                state["completion"] = comp
                state["comp_slider"] = slider
                state["comp_fade"] = fade
                state["launcher_frame"] = frame
        except Exception:
            log.config.debug("vitrina_ui: completion attach failed", exc_info=True)

        try:
            pc = getattr(win, "_prompt_container", None)
            if pc is not None:
                pframe = _DripFrame(win, pc, self)
                win._frogix_prompt_frame = pframe
                state["prompt_frame"] = pframe
        except Exception:
            log.config.debug("vitrina_ui: prompt frame attach failed", exc_info=True)

        try:
            kh = getattr(win, "_keyhint", None)
            if kh is not None:
                kh_frame = _KeyHintFrame(win, kh, self)
                win._frogix_keyhint_frame = kh_frame
                state["keyhint_frame"] = kh_frame
        except Exception:
            log.config.debug("vitrina_ui: keyhint frame attach failed", exc_info=True)

        try:
            dl = getattr(win, "_downloadview", None)
            if dl is not None:
                dl.setSpacing(6)
                dl.setItemDelegate(_VitrinaDownloadDelegate(dl, self))
                state["download"] = dl
        except Exception:
            log.config.debug("vitrina_ui: downloadview attach failed", exc_info=True)

        try:
            mv = getattr(win, "_messageview", None)
            if mv is not None:
                mv.setAutoFillBackground(False)
                state["msg_filter"] = _MessageViewFilter(mv, self)
        except Exception:
            log.config.debug("vitrina_ui: messageview attach failed", exc_info=True)

        win.destroyed.connect(lambda _o=None, wid=win_id: self._windows.pop(wid, None))
        self._windows[win_id] = state
        self._apply_window_qss(state)

    def _apply_window_qss(self, state: dict[str, Any]) -> None:
        win = state["win"]
        pal = self.palette
        ctrl_r = self.look["radius_control"]
        card_r = self.look["radius_card"]
        panel_r = self.look["radius_panel"]
        ui_font = self.look["ui_font"]

        # MainWindow stylesheet: HintLabel, QMenu, QToolTip
        try:
            hint_r = min(ctrl_r, 10)
            win.setStyleSheet(
                f"""
                HintLabel {{
                    background-color: {pal['accent']};
                    color: {pal['on_accent']};
                    font-family: "{ui_font}", sans-serif;
                    font-weight: 700;
                    font-size: 10pt;
                    border: none;
                    border-radius: {hint_r}px;
                    padding: 2px 7px;
                }}
                QToolTip {{
                    background-color: {pal['overlay']};
                    color: {pal['foreground']};
                    font-family: "{ui_font}", sans-serif;
                    border: none;
                    border-radius: {ctrl_r}px;
                    padding: 6px 10px;
                }}
                QMenu {{
                    background-color: {pal['overlay']};
                    color: {pal['foreground']};
                    font-family: "{ui_font}", sans-serif;
                    border: none;
                    border-radius: {card_r}px;
                    padding: 6px;
                }}
                QMenu::item {{
                    background-color: transparent;
                    padding: 6px 16px;
                    border-radius: {ctrl_r}px;
                }}
                QMenu::item:selected {{
                    background-color: {pal['accent']};
                    color: {pal['on_accent']};
                }}
                QMenu::item:disabled {{
                    color: {pal['faint']};
                }}
                QMenu::separator {{
                    height: 0px;
                    margin: 4px 10px;
                }}
                """
            )
        except RuntimeError:
            return

        # CompletionView: sits inside _LauncherFrame's 20px margins
        comp = state.get("completion")
        if comp is not None:
            try:
                comp.setStyleSheet(
                    f"""
                    QTreeView {{
                        background-color: {pal['sunken']};
                        alternate-background-color: {pal['sunken']};
                        color: {pal['foreground']};
                        font-family: "{ui_font}", sans-serif;
                        outline: 0;
                        border: none;
                        padding: 0px;
                    }}
                    QTreeView::item {{
                        border: none;
                    }}
                    QTreeView QScrollBar:vertical {{
                        width: 4px;
                        background: {pal['raised']};
                        margin: 2px 0px 2px 0px;
                        border-radius: 2px;
                        border: none;
                    }}
                    QTreeView QScrollBar::handle:vertical {{
                        background: {pal['border']};
                        border-radius: 2px;
                        min-height: 24px;
                    }}
                    QTreeView QScrollBar::handle:vertical:hover {{
                        background: {pal['subtle']};
                    }}
                    QTreeView QScrollBar::sub-line,
                    QTreeView QScrollBar::add-line,
                    QTreeView QScrollBar::add-page,
                    QTreeView QScrollBar::sub-page {{
                        border: none;
                        background: none;
                    }}
                    """
                )
                comp.viewport().update()
            except RuntimeError:
                pass

        frame = state.get("launcher_frame")
        if frame is not None:
            try:
                frame.update()
            except RuntimeError:
                pass

        pframe = state.get("prompt_frame")
        if pframe is not None:
            try:
                pframe.update()
            except RuntimeError:
                pass

        fade = state.get("comp_fade")
        if fade is not None:
            try:
                fade._sync()
            except RuntimeError:
                pass

        # DownloadView: sunken strip with comfortable padding
        dl = state.get("download")
        if dl is not None:
            try:
                dl.setStyleSheet(
                    f"""
                    QListView {{
                        background-color: {pal['sunken']};
                        border: none;
                        padding: 4px 8px;
                    }}
                    """
                )
                dl.viewport().update()
            except RuntimeError:
                pass

        # KeyHintView: transparent over _KeyHintFrame
        kh = getattr(win, "_keyhint", None)
        if kh is not None:
            try:
                kh.setStyleSheet(
                    f"""
                    QLabel {{
                        font-family: "{ui_font}", sans-serif;
                        font-size: 11pt;
                        color: {pal['foreground']};
                        background-color: transparent;
                        border: none;
                        padding: 16px 20px;
                    }}
                    """
                )
            except RuntimeError:
                pass

        kh_frame = state.get("keyhint_frame")
        if kh_frame is not None:
            try:
                kh_frame.update()
            except RuntimeError:
                pass

        # PromptContainer: connected Vitrina drip panel with pill inputs
        pc = getattr(win, "_prompt_container", None)
        if pc is not None:
            try:
                pc.setStyleSheet(
                    f"""
                    QWidget#PromptContainer {{
                        background-color: transparent;
                        color: {pal['foreground']};
                        font-family: "{ui_font}", sans-serif;
                        border: none;
                        padding: 18px 22px;
                    }}
                    QWidget#PromptContainer QLabel {{
                        background-color: transparent;
                        color: {pal['foreground']};
                        font-family: "{ui_font}", sans-serif;
                    }}
                    QWidget#PromptContainer QLineEdit {{
                        background-color: {pal['raised']};
                        color: {pal['foreground']};
                        font-family: "{ui_font}", sans-serif;
                        font-weight: 600;
                        border: none;
                        border-radius: {ctrl_r}px;
                        padding: 8px 14px;
                        selection-background-color: {pal['accent']};
                        selection-color: {pal['on_accent']};
                    }}
                    QWidget#PromptContainer QTreeView {{
                        background-color: {pal['raised']};
                        color: {pal['foreground']};
                        border: none;
                        border-radius: {ctrl_r}px;
                        padding: 6px;
                    }}
                    QWidget#PromptContainer QTreeView::item {{
                        padding: 4px 10px;
                        border-radius: {min(ctrl_r, 10)}px;
                    }}
                    QWidget#PromptContainer QTreeView::item:selected {{
                        background-color: {pal['accent']};
                        color: {pal['on_accent']};
                    }}
                    """
                )
            except RuntimeError:
                pass

        # StatusBar progress pill
        try:
            prog = win.status.prog
            prog.setStyleSheet(
                f"""
                QProgressBar {{
                    background-color: {pal['raised']};
                    border: none;
                    border-radius: 4px;
                    max-height: 8px;
                }}
                QProgressBar::chunk {{
                    background-color: {pal['accent']};
                    border-radius: 4px;
                }}
                """
            )
        except Exception:
            pass

        # MessageView toasts
        mf = state.get("msg_filter")
        if mf is not None:
            try:
                mf.apply()
            except RuntimeError:
                pass

        ctrl = state.get("tab_ctrl")
        if ctrl is not None:
            try:
                ctrl._bar.update()
            except RuntimeError:
                pass

    def refresh(self) -> None:
        """Reload palette and re-apply all Vitrina chrome styles."""
        self.palette = _load_palette()
        for win in list(objreg.window_registry.values()):
            self._attach_window(win)
        for state in list(self._windows.values()):
            self._apply_window_qss(state)


def refresh() -> None:
    """Refresh Vitrina chrome after a live palette update (called by ricelive)."""
    mgr = getattr(log, "_frogix_vitrina_ui", None)
    if mgr is not None:
        mgr.refresh()


def start(look: dict[str, Any] | None = None) -> None:
    """Install Vitrina chrome once qutebrowser's MainWindow exists."""
    look_cfg = dict(look or {})

    def _init() -> None:
        mgr = getattr(log, "_frogix_vitrina_ui", None)
        if mgr is None:
            log._frogix_vitrina_ui = _VitrinaManager(look_cfg)
        else:
            mgr.look.update(look_cfg)
            mgr.refresh()

    QTimer.singleShot(0, _init)
