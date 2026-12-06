"""Diagnostic build only: timing log for opening Browse, and a UI-freeze watchdog.

Writes browse-diagnostic.log in the user's data folder (%APPDATA%\\WeatherFast).
Every line has seconds since the app started and the thread. The watchdog
notices when the UI thread stops answering for more than _STALL seconds and
writes what it was doing (its Python stack), once per freeze, then how long
the freeze lasted.

``--old-browse-fill`` brings back the row-by-row drop-down fill, so the same
machine can show the old behavior and the fixed one in one log.
"""

import ctypes
import os
import platform
import subprocess
import sys
import threading
import time
import traceback

import wx

from . import __version__

BUILD = "diagnostic bld01"
_STALL = 0.5        # seconds without a heartbeat before it counts as a freeze
_BEAT = 0.1

_t0 = time.perf_counter()
_lock = threading.Lock()
_path = None
old_fill = False


def log(msg):
    line = f"{time.perf_counter() - _t0:9.3f} [{threading.current_thread().name}] {msg}\n"
    with _lock:
        if _path:
            try:
                with open(_path, "a", encoding="utf-8") as f:
                    f.write(line)
            except OSError:
                pass


def start(folder, argv):
    global _path, old_fill
    old_fill = "--old-browse-fill" in argv
    _path = os.path.join(folder, "browse-diagnostic.log")
    log("=" * 60)
    log(f"WeatherFast {__version__} ({BUILD}) started {time.strftime('%Y-%m-%d %H:%M:%S')}")
    log(f"drop-down fill: {'OLD row by row (--old-browse-fill)' if old_fill else 'NEW one call'}")
    log(f"Windows {platform.version()} {platform.machine()}, {os.cpu_count()} logical CPUs, "
        f"Python {platform.python_version()}, wx {wx.version()}")
    threading.Thread(target=_processes, name="diag-procs", daemon=True).start()
    threading.Thread(target=_watchdog, name="diag-watchdog", daemon=True).start()


def _processes():
    """Which screen readers and assistive programs are running (names only)."""
    names = ("jfw", "nvda", "narrator", "zoomtext", "fusion", "dolphin", "magnify",
             "wfmonitor", "sapisvr")
    try:
        out = subprocess.run(["tasklist", "/fo", "csv", "/nh"], capture_output=True, text=True,
                             timeout=20, creationflags=0x08000000).stdout
        found = sorted({line.split('","')[0].strip('"') for line in out.splitlines()
                        if any(n in line.lower() for n in names)})
        log(f"assistive programs running: {', '.join(found) or 'none found'}")
    except Exception as exc:  # noqa: BLE001
        log(f"couldn't list processes: {exc}")


_last_beat = time.perf_counter()


def _beat():
    global _last_beat
    _last_beat = time.perf_counter()


def _watchdog():
    main_id = threading.main_thread().ident
    stalled_since = None
    while True:
        time.sleep(_BEAT)
        app = wx.GetApp()
        if app is None:
            continue
        try:
            wx.CallAfter(_beat)
        except Exception:  # noqa: BLE001 - app shutting down
            return
        gap = time.perf_counter() - _last_beat
        if gap > _STALL and stalled_since is None:
            stalled_since = _last_beat
            frame = sys._current_frames().get(main_id)
            stack = "".join(traceback.format_stack(frame)[-12:]) if frame else "(no frame)"
            log(f"UI THREAD NOT ANSWERING for {gap:.2f}s; it is in:\n{stack}")
        elif gap <= _STALL and stalled_since is not None:
            log(f"UI thread answering again after {_last_beat - stalled_since:.2f}s")
            stalled_since = None


def describe(win):
    if win is None:
        return "nothing in this app"
    try:
        label = win.GetLabel() if hasattr(win, "GetLabel") else ""
        top = wx.GetTopLevelParent(win)
        return (f"{type(win).__name__} '{label[:40]}' in "
                f"'{top.GetTitle() if top else '?'}'")
    except Exception as exc:  # noqa: BLE001
        return f"(couldn't describe: {exc})"


def foreground():
    try:
        u = ctypes.windll.user32
        h = u.GetForegroundWindow()
        buf = ctypes.create_unicode_buffer(256)
        u.GetWindowTextW(h, buf, 256)
        return f"'{buf.value}'"
    except Exception:  # noqa: BLE001
        return "?"


def watch_dialog(dlg):
    """Log when the dialog shows, activates, first goes idle, and where focus
    goes during its first 10 seconds."""
    opened = time.perf_counter()
    seen = {"idle": False}

    def on_show(e):
        log(f"dialog EVT_SHOW shown={e.IsShown()}")
        e.Skip()

    def on_activate(e):
        log(f"dialog EVT_ACTIVATE active={e.GetActive()} foreground={foreground()}")
        e.Skip()

    def on_idle(e):
        if not seen["idle"]:
            seen["idle"] = True
            log(f"dialog first idle; focus: {describe(wx.Window.FindFocus())}; "
                f"foreground={foreground()}")
        e.Skip()

    def on_focus(e):
        if time.perf_counter() - opened < 10:
            log(f"focus moved to {describe(e.GetWindow())}")
        e.Skip()

    dlg.Bind(wx.EVT_SHOW, on_show)
    dlg.Bind(wx.EVT_ACTIVATE, on_activate)
    dlg.Bind(wx.EVT_IDLE, on_idle)
    dlg.Bind(wx.EVT_CHILD_FOCUS, on_focus)
    for ms in (500, 2000, 5000):
        wx.CallLater(ms, lambda ms=ms: dlg and log(
            f"{ms} ms after ShowModal: focus {describe(wx.Window.FindFocus())}; "
            f"foreground={foreground()}"))
