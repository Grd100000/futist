#!/usr/bin/env python3
"""Futist portrait panel: a dithered anime idle loop on the desktop that reacts to music.

Sits on the Wayland BOTTOM layer exactly over the wallpaper's FIG. 01 frame (40,128 560x760).
- Rotates through the characters in roster.json (random order): on track change (MPRIS) or every SWITCH_LOOPS loops.
- cava (pipewire) drives it: bass hits tear/flash/RGB-split the image, overall energy speeds the loop.
- Pauses rendering while a window covers the panel; follows Noctalia light/dark mode (SIGUSR1 or poll).
"""
import os
import sys

LIB = "/usr/lib/libgtk4-layer-shell.so"
if LIB not in os.environ.get("LD_PRELOAD", ""):         # layer-shell must load before libwayland
    os.environ["LD_PRELOAD"] = (LIB + " " + os.environ.get("LD_PRELOAD", "")).strip()
    os.execv(sys.executable, [sys.executable] + sys.argv)

import ctypes
import json
import math
import random
import signal
import socket
import subprocess
import threading
import time

import cairo
import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
gi.require_version("GLibUnix", "2.0")
gi.require_version("Gtk4LayerShell", "1.0")
from gi.repository import Gdk, Gio, GLib, GLibUnix, Gtk, Gtk4LayerShell as LS  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from render import H, W, Cast, Renderer, compose, PALETTE as PALETTE_FILE  # noqa: E402

MONITOR = os.environ.get("FUTIST_MONITOR")   # None = first monitor (name changes between GPU ports)
X, Y = 40, 128                 # panel position on the monitor (PANELS["orb"])
FPS = 25
CLIP_FPS = 24
SWITCH_LOOPS = 4               # alternate subjects at least this often
TRANS_S = 0.7                  # dissolve duration between subjects
BARS = 16
CAVA_CONF = os.path.join(HERE, "cava.conf")
SAVER_PID = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/run/user/%d" % os.getuid()), "futist-screensaver.pid")


def log(*a):
    print("[futist-portrait]", *a, flush=True)


# --------------------------------------------------------------------------- audio

class Audio(threading.Thread):
    """Reads raw 8-bit bars from cava; keeps energy, bass and a decaying beat pulse."""

    def __init__(self):
        super().__init__(daemon=True)
        self.energy = 0.0
        self.bass = 0.0
        self.beat_at = 0.0     # monotonic time of the last detected bass hit
        self.beat_amp = 0.0
        self.proc = None

    def run(self):
        if os.environ.get("FUTIST_DEMO"):                    # synthetic 124 bpm kick, for testing without music
            t0 = time.monotonic()
            while True:
                ph = ((time.monotonic() - t0) * 124 / 60) % 1
                self.energy = 0.35 + 0.25 * math.exp(-ph * 6)
                if ph < 0.05 and time.monotonic() - self.beat_at > 0.3:
                    self.beat_at, self.beat_amp = time.monotonic(), 0.9
                time.sleep(1 / 60)
        libc = ctypes.CDLL("libc.so.6")
        while True:
            try:
                self.proc = subprocess.Popen(
                    ["cava", "-p", CAVA_CONF], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                    preexec_fn=lambda: libc.prctl(1, signal.SIGTERM))   # die with us
                self._read(self.proc.stdout)
            except Exception as e:  # noqa: BLE001
                log("cava error:", e)
            self.energy = self.bass = 0.0
            time.sleep(3)

    def _read(self, f):
        slow, last = 0.0, 0.0
        while True:
            b = f.read(BARS)
            if len(b) < BARS:
                return
            v = [x / 255 for x in b]
            bass = (v[0] + v[1] + v[2]) / 3
            self.energy = sum(v) / BARS
            self.bass = bass
            slow += (bass - slow) * 0.045                     # ~0.5 s running average at 40 fps
            now = time.monotonic()
            if bass > 0.32 and bass - slow > 0.13 and now - last > 0.18:
                last = now
                self.beat_at = now
                self.beat_amp = min(1.0, 0.45 + (bass - slow) * 2.2)


# --------------------------------------------------------------------------- hyprland

def hypr_json(*args):
    try:
        return json.loads(subprocess.run(["hyprctl", "-j", *args], capture_output=True, timeout=2).stdout)
    except Exception:  # noqa: BLE001
        return None


def panel_covered():
    mons, clients = hypr_json("monitors"), hypr_json("clients")
    if not mons or clients is None:
        return False
    mon = next((m for m in mons if MONITOR in (None, m.get("name"))), None)
    if not mon:
        return False
    visible = {mon["activeWorkspace"]["id"], mon.get("specialWorkspace", {}).get("id", 0)}
    ox, oy = mon.get("x", 0), mon.get("y", 0)
    px0, py0, px1, py1 = ox + X, oy + Y, ox + X + W, oy + Y + H
    for c in clients:
        if not c.get("mapped", True) or c.get("hidden") or c["workspace"]["id"] not in visible:
            continue
        (cx, cy), (cw, ch) = c["at"], c["size"]
        if cx < px1 and cx + cw > px0 and cy < py1 and cy + ch > py0:
            return True
    return False


class HyprEvents(threading.Thread):
    """Calls back (on the GTK thread) whenever window layout may have changed."""

    def __init__(self, cb):
        super().__init__(daemon=True)
        self.cb = cb

    def run(self):
        path = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/run/user/%d" % os.getuid()), "hypr",
                            os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", ""), ".socket2.sock")
        keys = ("workspace", "openwindow", "closewindow", "movewindow", "changefloatingmode",
                "fullscreen", "activewindowv2", "activespecial", "focusedmon", "minimized")
        while True:
            try:
                s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                s.connect(path)
                buf = b""
                while True:
                    data = s.recv(4096)
                    if not data:
                        break
                    buf += data
                    *lines, buf = buf.split(b"\n")
                    if any(ln.split(b">>")[0].decode(errors="ignore") in keys for ln in lines):
                        GLib.idle_add(self.cb)
            except Exception as e:  # noqa: BLE001
                log("socket2:", e)
            time.sleep(2)


# --------------------------------------------------------------------------- app

def theme_mode():
    try:
        m = subprocess.run(["noctalia", "msg", "theme-mode-get"], capture_output=True, text=True, timeout=2).stdout.strip()
        return m if m in ("light", "dark") else None
    except Exception:  # noqa: BLE001
        return None


class Portrait:
    def __init__(self, app):
        self.app = app
        t = time.monotonic()
        self.rnd = random.Random()
        self.cast = Cast()
        self.ci = self.rnd.randrange(len(self.cast))
        self.cast.get(self.ci)
        self.upcoming = None                    # character being loaded for the next change
        log("cast of %d, starting with %s (%.1fs)" % (len(self.cast), self.cast.get(self.ci).title, time.monotonic() - t))
        self.mode = theme_mode() or "dark"
        self.r = Renderer([], self.mode)
        self.audio = Audio()
        self.audio.start()

        self.pos, self.loops, self.since_switch = 0.0, 0, 0
        self.next_ci, self.next_pos, self.trans = None, 0.0, 0.0
        self.rate, self.energy, self.quiet_for = 1.0, 0.0, 99.0
        self.pulse, self.seen_beat = 0.0, 0.0
        self.next_micro = time.monotonic() + 8
        self.last_switch = time.monotonic()
        self.title = None
        self.covered = False
        self.last_t = time.monotonic()
        self.surf = self.buf = None

        self.win = Gtk.Window(application=app)
        LS.init_for_window(self.win)
        LS.set_namespace(self.win, "futist-portrait")
        LS.set_layer(self.win, LS.Layer.BOTTOM)
        LS.set_keyboard_mode(self.win, LS.KeyboardMode.NONE)
        LS.set_exclusive_zone(self.win, -1)             # position from the screen edge, ignore the bar
        for edge, m in ((LS.Edge.TOP, Y), (LS.Edge.LEFT, X)):
            LS.set_anchor(self.win, edge, True)
            LS.set_margin(self.win, edge, m)
        mons = Gdk.Display.get_default().get_monitors()
        for i in range(mons.get_n_items()):
            if MONITOR and mons.get_item(i).get_connector() == MONITOR:
                LS.set_monitor(self.win, mons.get_item(i))
        self.win.set_default_size(W, H)
        self.area = Gtk.DrawingArea()
        self.area.set_content_width(W)
        self.area.set_content_height(H)
        self.area.set_draw_func(self.draw)
        self.win.set_child(self.area)
        self.win.connect("realize", lambda w: w.get_surface().set_input_region(cairo.Region()))  # click-through
        self.win.present()

        GLib.timeout_add(1000 // FPS, self.tick)
        GLib.timeout_add_seconds(3, self.poll)
        GLibUnix.signal_add(GLib.PRIORITY_DEFAULT, signal.SIGUSR1, self.refresh_mode)
        HyprEvents(self.check_cover).start()
        self.watch_mpris()
        self.check_cover()

    # ---- external state
    def refresh_mode(self, *_):
        m = theme_mode()
        try:   # a new colour scheme in the same mode: the palette file changed
            stamp = os.stat(PALETTE_FILE).st_mtime
        except OSError:
            stamp = None
        if (m and m != self.mode) or stamp != getattr(self, "pal_stamp", stamp):
            self.mode = m or self.mode
            self.r.set_mode(self.mode)
            log("mode ->", self.mode)
            self.area.queue_draw()
        self.pal_stamp = stamp
        return True

    def poll(self):
        self.check_cover()
        if int(time.monotonic()) % 12 < 3:
            self.refresh_mode()
        return True

    def check_cover(self):
        c = os.path.exists(SAVER_PID) or panel_covered()   # the screensaver covers everything
        if c != self.covered:
            self.covered = c
            self.last_t = time.monotonic()
        return False

    def watch_mpris(self):
        def on_props(_conn, _sender, _path, _iface, _sig, params):
            iface, changed, _ = params.unpack()
            if iface != "org.mpris.MediaPlayer2.Player" or "Metadata" not in changed:
                return
            md = changed["Metadata"]
            title = md.get("xesam:title") or md.get("mpris:trackid")
            if title and title != self.title:
                if self.title is not None:
                    self.request_switch("track")
                self.title = title
        try:
            bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
            bus.signal_subscribe(None, "org.freedesktop.DBus.Properties", "PropertiesChanged",
                                 "/org/mpris/MediaPlayer2", None, Gio.DBusSignalFlags.NONE, on_props)
        except Exception as e:  # noqa: BLE001
            log("mpris:", e)

    def request_switch(self, why):
        """Start loading another character; start_switch() dissolves to it once it is in memory."""
        if self.next_ci is None and self.upcoming is None and time.monotonic() - self.last_switch > 6:
            self.upcoming, self.why = self.cast.pick(self.rnd, self.ci), why
            if self.upcoming is not None:
                self.cast.load(self.upcoming)

    def start_switch(self):
        if self.upcoming in self.cast.failed:
            self.upcoming = None
        elif self.upcoming is not None and self.cast.ready(self.upcoming):
            self.next_ci, self.next_pos, self.trans = self.upcoming, 0.0, 0.0
            self.upcoming = None
            self.last_switch = time.monotonic()
            self.pulse = max(self.pulse, 0.5)
            log("switch (%s) -> %s" % (self.why, self.cast.get(self.next_ci).title))

    # ---- animation
    def tick(self):
        now = time.monotonic()
        dt = min(0.2, now - self.last_t)
        self.last_t = now
        if self.covered:
            return True
        a = self.audio
        self.energy += (a.energy - self.energy) * (1 - math.exp(-dt / 0.6))
        self.quiet_for = self.quiet_for + dt if a.energy < 0.02 else 0.0
        idle = self.quiet_for > 2.0
        target = 0.7 if idle else min(1.5, 0.85 + 0.7 * self.energy)
        self.rate += (target - self.rate) * (1 - math.exp(-dt / 0.8))

        if a.beat_at > self.seen_beat:                     # new bass hit
            self.seen_beat = a.beat_at
            self.pulse = max(self.pulse, a.beat_amp)
        if idle and now > self.next_micro:                 # rare small glitch while silent
            self.pulse = max(self.pulse, 0.3)
            self.next_micro = now + self.rnd.uniform(9, 16)
        self.pulse *= math.exp(-dt / 0.16)

        clip = self.cast.get(self.ci)
        step = dt * CLIP_FPS * self.rate
        self.pos += step
        if self.pos >= clip.loop_len:
            self.pos -= clip.loop_len
            self.loops += 1
            self.since_switch += 1
            if self.since_switch >= SWITCH_LOOPS:
                self.request_switch("loops")
        self.start_switch()
        if self.next_ci is not None:
            self.next_pos += step
            self.trans += dt / TRANS_S
            if self.trans >= 1:
                self.ci, self.pos = self.next_ci, self.next_pos
                self.next_ci, self.trans, self.since_switch = None, 0.0, 0
                clip = self.cast.get(self.ci)
                self.cast.only(self.ci)

        p = self.pulse
        st = {
            "clip": clip, "pos": self.pos,
            "next_clip": self.cast.get(self.next_ci) if self.next_ci is not None else None,
            "next_pos": self.next_pos, "trans": self.trans,
            "glitch": p ** 1.4, "flash": max(0.0, p - 0.55) * 2, "rgbsplit": min(1.0, p * 0.9 + 0.12 * self.energy),
            "pulse": p, "subject": clip.title, "source": clip.source, "fig": self.ci + 1, "frame": int(self.pos), "frames": clip.loop_len,
            "energy": self.energy, "rate": self.rate, "loops": self.loops, "idle": idle,
        }
        self.surf, self.buf = compose(self.r, st)
        self.area.queue_draw()
        return True

    def draw(self, _area, cr, _w, _h):
        if self.surf is not None:
            cr.set_source_surface(self.surf, 0, 0)
            cr.paint()


def main():
    app = Gtk.Application(application_id="dev.ri.FutistPortrait", flags=Gio.ApplicationFlags.NON_UNIQUE)
    holder = {}

    def activate(a):
        holder["p"] = Portrait(a)

    app.connect("activate", activate)
    for sig in (signal.SIGTERM, signal.SIGINT):
        GLibUnix.signal_add(GLib.PRIORITY_DEFAULT, sig, lambda *_: (app.quit(), False)[1])
    app.run([])
    p = holder.get("p")
    if p and p.audio.proc:
        p.audio.proc.terminate()


if __name__ == "__main__":
    main()
