#!/usr/bin/env python3
"""Futist screensaver: the dithered portrait loop full screen, with clock and standby ledger.

Started by Noctalia's idle "screensaver" behaviour (see futist-screensaver start|stop).
- Full-screen OVERLAY layer that takes the keyboard; any key, click, scroll or real mouse
  movement closes it (the input is swallowed, so nothing gets typed into a window).
- Music reactive like the desktop panel (cava): bass hits glitch the portrait, spectrum below.
- Stops drawing while the monitor is off (DPMS) and pauses the desktop panel while it runs.
"""
import os
import sys

LIB = "/usr/lib/libgtk4-layer-shell.so"
if LIB not in os.environ.get("LD_PRELOAD", ""):
    os.environ["LD_PRELOAD"] = (LIB + " " + os.environ.get("LD_PRELOAD", "")).strip()
    os.execv(sys.executable, [sys.executable] + sys.argv)

import ctypes
import json
import locale
import math
import random
import signal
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
import saver_render as S  # noqa: E402

RUN = os.environ.get("XDG_RUNTIME_DIR", "/run/user/%d" % os.getuid())
PIDFILE = os.path.join(RUN, "futist-screensaver.pid")   # the desktop panel pauses while this exists
FPS = 25
CLIP_FPS = 24
SWITCH_LOOPS = 3
TRANS_S = 0.7
BARS = 16
CAVA_CONF = os.path.expanduser("~/.config/noctalia/futist/portrait/cava.conf")
GRACE_S = 1.0          # ignore input this long after appearing (cursor settle, key release)
MOVE_PX = 14           # mouse must move this far to dismiss


def log(*a):
    import time
    print(time.strftime("%Y-%m-%d %H:%M:%S"), "[futist-screensaver]", *a, flush=True)


class Audio(threading.Thread):
    def __init__(self):
        super().__init__(daemon=True)
        self.energy = self.bass = 0.0
        self.bars = [0.0] * BARS
        self.beat_at, self.beat_amp = 0.0, 0.0
        self.proc = None

    def run(self):
        libc = ctypes.CDLL("libc.so.6")
        while True:
            try:
                self.proc = subprocess.Popen(["cava", "-p", CAVA_CONF], stdout=subprocess.PIPE,
                                             stderr=subprocess.DEVNULL,
                                             preexec_fn=lambda: libc.prctl(1, signal.SIGTERM))
                slow, last = 0.0, 0.0
                while True:
                    b = self.proc.stdout.read(BARS)
                    if len(b) < BARS:
                        break
                    v = [x / 255 for x in b]
                    self.bars = v
                    bass = (v[0] + v[1] + v[2]) / 3
                    self.energy, self.bass = sum(v) / BARS, bass
                    slow += (bass - slow) * 0.045
                    now = time.monotonic()
                    if bass > 0.32 and bass - slow > 0.13 and now - last > 0.18:
                        last = self.beat_at = now
                        self.beat_amp = min(1.0, 0.45 + (bass - slow) * 2.2)
            except Exception as e:  # noqa: BLE001
                log("cava:", e)
            self.energy = self.bass = 0.0
            time.sleep(3)


def theme_mode():
    try:
        m = subprocess.run(["noctalia", "msg", "theme-mode-get"], capture_output=True, text=True, timeout=2).stdout.strip()
        return m if m in ("light", "dark") else "dark"
    except Exception:  # noqa: BLE001
        return "dark"


def now_playing():
    """'Artist — Title' of a playing MPRIS player, else None."""
    try:
        bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
        names = bus.call_sync("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "ListNames",
                              None, GLib.VariantType("(as)"), 0, 1000, None).unpack()[0]
        for n in names:
            if not n.startswith("org.mpris.MediaPlayer2."):
                continue
            get = lambda prop: bus.call_sync(n, "/org/mpris/MediaPlayer2", "org.freedesktop.DBus.Properties", "Get",
                                             GLib.Variant("(ss)", ("org.mpris.MediaPlayer2.Player", prop)),
                                             GLib.VariantType("(v)"), 0, 500, None).unpack()[0]
            if get("PlaybackStatus") != "Playing":
                continue
            md = get("Metadata")
            title = md.get("xesam:title") or ""
            artist = ", ".join(md.get("xesam:artist") or [])
            return (artist + " — " + title) if artist else (title or None)
    except Exception:  # noqa: BLE001
        pass
    return None


def monitor_on():
    try:
        mons = json.loads(subprocess.run(["hyprctl", "-j", "monitors"], capture_output=True, timeout=2).stdout)
        return any(m.get("dpmsStatus", True) for m in mons)
    except Exception:  # noqa: BLE001
        return True


class Saver:
    def __init__(self, app):
        self.app = app
        self.mode = theme_mode()
        t = time.monotonic()
        self.rnd = random.Random()
        self.cast = S.R.Cast()
        self.ci = self.rnd.randrange(len(self.cast))
        self.cast.get(self.ci)
        self.upcoming = None                    # character being loaded for the next change
        log("cast of %d loaded in %.1fs" % (len(self.cast), time.monotonic() - t))
        self.audio = Audio()
        self.audio.start()
        self.pos, self.loops, self.since = 0.0, 0, 0
        self.next_ci, self.next_pos, self.trans = None, 0.0, 0.0
        self.rate, self.energy, self.quiet_for, self.pulse, self.seen_beat = 0.8, 0.0, 99.0, 0.0, 0.0
        self.bars = [0.0] * BARS
        self.next_micro = time.monotonic() + 8
        self.t0 = self.last_t = time.monotonic()
        self.idle_base = float(os.environ.get("FUTIST_IDLE_BASE", "600"))   # seconds idle before we started
        self.track, self.screen_on = None, True
        self.start_xy = None

        self.win = Gtk.Window(application=app)
        LS.init_for_window(self.win)
        LS.set_namespace(self.win, "futist-screensaver")
        LS.set_layer(self.win, LS.Layer.OVERLAY)
        LS.set_keyboard_mode(self.win, LS.KeyboardMode.EXCLUSIVE)
        LS.set_exclusive_zone(self.win, -1)
        for e in (LS.Edge.TOP, LS.Edge.BOTTOM, LS.Edge.LEFT, LS.Edge.RIGHT):
            LS.set_anchor(self.win, e, True)
        mon = Gdk.Display.get_default().get_monitors().get_item(0)
        g = mon.get_geometry()
        self.sw, self.sh = g.width, g.height
        self.comp = S.Composer(self.sw, self.sh, [], self.mode)
        self.surf = cairo.ImageSurface(cairo.FORMAT_RGB24, self.sw, self.sh)
        self.area = Gtk.DrawingArea()
        self.area.set_draw_func(self.draw)
        self.area.set_cursor(Gdk.Cursor.new_from_name("none"))
        self.win.set_child(self.area)

        keys = Gtk.EventControllerKey()
        keys.connect("key-pressed", lambda *_: self.dismiss("key"))
        self.win.add_controller(keys)
        click = Gtk.GestureClick(button=0)
        click.connect("pressed", lambda *_: self.dismiss("click"))
        self.win.add_controller(click)
        scroll = Gtk.EventControllerScroll(flags=Gtk.EventControllerScrollFlags.BOTH_AXES)
        scroll.connect("scroll", lambda *_: self.dismiss("scroll"))
        self.win.add_controller(scroll)
        motion = Gtk.EventControllerMotion()
        motion.connect("motion", self.on_motion)
        self.win.add_controller(motion)

        self.tick()
        self.win.present()
        GLib.timeout_add(1000 // FPS, self.tick)
        GLib.timeout_add_seconds(3, self.poll)
        self.poll()

    def dismiss(self, why):
        if time.monotonic() - self.t0 > GRACE_S:
            log("dismissed by", why)
            self.app.quit()
        return True

    def on_motion(self, _c, x, y):
        if time.monotonic() - self.t0 < GRACE_S or self.start_xy is None:
            self.start_xy = (x, y)
            return
        if math.hypot(x - self.start_xy[0], y - self.start_xy[1]) > MOVE_PX:
            self.dismiss("mouse")

    def poll(self):
        def work():
            track, on, mode = now_playing(), monitor_on(), theme_mode()
            GLib.idle_add(self.apply_poll, track, on, mode)
        threading.Thread(target=work, daemon=True).start()
        return True

    def apply_poll(self, track, on, mode):
        self.track, self.screen_on = track, on
        if mode != self.mode:
            self.mode = mode
            self.comp.set_mode(mode)
        return False

    def tick(self):
        now = time.monotonic()
        dt = min(0.2, now - self.last_t)
        self.last_t = now
        if not self.screen_on:
            return True
        a = self.audio
        self.energy += (a.energy - self.energy) * (1 - math.exp(-dt / 0.6))
        self.quiet_for = self.quiet_for + dt if a.energy < 0.02 else 0.0
        quiet = self.quiet_for > 2.0
        target = 0.7 if quiet else min(1.5, 0.85 + 0.7 * self.energy)
        self.rate += (target - self.rate) * (1 - math.exp(-dt / 0.8))
        if a.beat_at > self.seen_beat:
            self.seen_beat = a.beat_at
            self.pulse = max(self.pulse, a.beat_amp)
        if quiet and now > self.next_micro:
            self.pulse = max(self.pulse, 0.3)
            self.next_micro = now + self.rnd.uniform(9, 16)
        self.pulse *= math.exp(-dt / 0.16)
        for i, v in enumerate(a.bars if not quiet else [0.0] * BARS):
            self.bars[i] = v if v > self.bars[i] else self.bars[i] + (v - self.bars[i]) * min(1, 7 * dt)

        clip = self.cast.get(self.ci)
        step = dt * CLIP_FPS * self.rate
        self.pos += step
        if self.pos >= clip.loop_len:
            self.pos -= clip.loop_len
            self.loops += 1
            self.since += 1
            if self.since >= SWITCH_LOOPS and self.next_ci is None and self.upcoming is None:
                self.upcoming = self.cast.pick(self.rnd, self.ci)     # loads from disk, then dissolves
                if self.upcoming is not None:
                    self.cast.load(self.upcoming)
        if self.upcoming in self.cast.failed:
            self.upcoming = None
        elif self.upcoming is not None and self.cast.ready(self.upcoming):
            self.next_ci, self.next_pos, self.trans = self.upcoming, 0.0, 0.0
            self.upcoming = None
        if self.next_ci is not None:
            self.next_pos += step
            self.trans += dt / TRANS_S
            if self.trans >= 1:
                self.ci, self.pos = self.next_ci, self.next_pos
                self.next_ci, self.trans, self.since = None, 0.0, 0
                clip = self.cast.get(self.ci)
                self.cast.only(self.ci)

        p = self.pulse
        st = {
            "clip": clip, "pos": self.pos,
            "next_clip": self.cast.get(self.next_ci) if self.next_ci is not None else None,
            "next_pos": self.next_pos, "trans": self.trans,
            "glitch": p ** 1.4, "flash": max(0.0, p - 0.55) * 2, "rgbsplit": min(1.0, p * 0.9 + 0.12 * self.energy),
            "pulse": p, "subject": clip.title, "fig": self.ci + 1, "frame": int(self.pos), "frames": clip.loop_len,
            "energy": self.energy, "rate": self.rate, "loops": self.loops, "quiet": quiet,
            "t": now - self.t0, "now": time.localtime(), "idle_s": self.idle_base + (now - self.t0),
            "track": self.track, "bars": self.bars, "fade": min(1.0, (now - self.t0) / 1.5),
        }
        self.comp.frame(st, self.surf)
        self.area.queue_draw()
        return True

    def draw(self, _a, cr, _w, _h):
        cr.set_source_surface(self.surf, 0, 0)
        cr.paint()


def main():
    try:
        pid = int(open(PIDFILE).read())
        os.kill(pid, 0)
        log("already running as", pid)
        return
    except (OSError, ValueError):
        pass
    open(PIDFILE, "w").write(str(os.getpid()))
    locale.setlocale(locale.LC_TIME, "")
    app = Gtk.Application(application_id="dev.ri.FutistScreensaver", flags=Gio.ApplicationFlags.NON_UNIQUE)
    holder = {}
    app.connect("activate", lambda a: holder.setdefault("s", Saver(a)))
    for sig in (signal.SIGTERM, signal.SIGINT):
        GLibUnix.signal_add(GLib.PRIORITY_DEFAULT, sig, lambda *_: (app.quit(), False)[1])
    try:
        app.run([])
    finally:
        s = holder.get("s")
        if s and s.audio.proc:
            s.audio.proc.terminate()
        try:
            if int(open(PIDFILE).read()) == os.getpid():
                os.remove(PIDFILE)
        except (OSError, ValueError):
            pass


if __name__ == "__main__":
    main()
