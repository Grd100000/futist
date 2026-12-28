"""Futist portrait renderer: idle-loop clips -> Bayer-dithered Futist palette + music-driven glitch.

Pure numpy/cairo, no GTK, so it can be tested offline (see test.py).
All image work happens on a CELL-pixel grid (280x380 for a 560x760 panel) and is
upscaled with nearest-neighbour at the end, like the dithered orb on the wallpaper.
"""
import ctypes
import json
import math
import os
import random
import subprocess
import sys
import threading

import cairo
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import futistconf  # noqa: E402  (~/.config/futist/futist.toml)

HERE = os.path.dirname(os.path.abspath(__file__))
HOST_LABEL = futistconf.label("identity.host")
# the active Noctalia scheme, resolved by futist/colors/resolve.py; Futist.json only before it first runs
PALETTE = next(p for p in (os.path.expanduser("~/.local/state/futist/palette.json"),
                           os.path.expanduser("~/.config/noctalia/palettes/Futist.json")) if os.path.exists(p))
MONO, SANS = "IBM Plex Mono", "IBM Plex Sans"
SANS_COND = "IBM Plex Sans Condensed"
W, H = 560, 760          # panel size (matches PANELS["orb"] in make-wallpapers.py)
CELL = 2                 # dither pixel size
GW, GH = W // CELL, H // CELL
XFADE = 8                # frames blended across the loop seam
BAYER = (np.array([[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]], np.float32) + 0.5) / 16
THRESH = np.tile(BAYER, (GH // 4 + 1, GW // 4 + 1))[:GH, :GW]


def configure(w, h, cell=CELL):
    """Change the output size (and dither cell) for this process, e.g. the full-screen
    screensaver. Call before creating Clips/Renderers; the panel never calls it."""
    global W, H, CELL, GW, GH, THRESH
    W, H, CELL = w, h, cell
    GW, GH = W // CELL, H // CELL
    THRESH = np.tile(BAYER, (GH // 4 + 1, GW // 4 + 1))[:GH, :GW]


def hexrgb(h):
    h = h.lstrip("#")
    return np.array([int(h[i:i + 2], 16) for i in (0, 2, 4)], np.float32)


def mix(a, b, t):
    return a * (1 - t) + b * t


# --------------------------------------------------------------------------- palette

def load_palette(mode):
    with open(PALETTE) as f:
        c = json.load(f)[mode]
    ink, ink2 = hexrgb(c["on_surface"]), hexrgb(c["on_surface_variant"])
    sec, ter, prim = hexrgb(c["secondary"]), hexrgb(c["tertiary"]), hexrgb(c["primary"])
    if mode == "light":
        face = hexrgb(c["surface_container"])
        tones = [ink, mix(sec, ink, 0.55), sec, mix(face, ter, 0.55), face]
        gamma, lift = 0.95, 0.0
    else:
        face = hexrgb(c.get("panel", "#121419"))   # same panel face the wallpaper uses in dark mode
        tones = [face, mix(face, sec, 0.22), mix(face, sec, 0.48), sec, mix(sec, ink, 0.38)]
        gamma, lift = 1.35, 0.0
    return {
        "mode": mode,
        "lut": np.stack(tones).clip(0, 255).astype(np.uint8),
        "gamma": gamma, "lift": lift,
        "face": face / 255, "line": hexrgb(c["outline_variant"]) / 255,
        "ink": ink / 255, "ink2": ink2 / 255,
        "accent": prim / 255, "accent_u8": prim.astype(np.uint8),
        "on_accent": hexrgb(c["on_primary"]) / 255,
    }


# --------------------------------------------------------------------------- clips

def probe_source(path):
    """The SOURCE caption, from the file itself: its `comment` tag if it has one (e.g. the tool that made it,
    ffmpeg -c copy -metadata comment="MINIMAX-H3 · IDLE LOOP"), else codec, size and frame rate, which are
    always true."""
    try:
        out = subprocess.run(
            ["ffprobe", "-v", "error", "-select_streams", "v:0",
             "-show_entries", "format_tags=comment:stream=codec_name,width,height,r_frame_rate", "-of", "json", path],
            check=True, capture_output=True, text=True).stdout
        info = json.loads(out)
    except (OSError, subprocess.CalledProcessError, ValueError):
        return "UNKNOWN"
    tag = (info.get("format", {}).get("tags", {}) or {}).get("comment", "").strip()
    if tag:
        return tag.upper()[:34]
    s = (info.get("streams") or [{}])[0]
    codec = {"h264": "H.264", "hevc": "H.265", "av1": "AV1", "vp9": "VP9"}.get(s.get("codec_name"), (s.get("codec_name") or "?").upper())
    num, _, den = (s.get("r_frame_rate") or "0/1").partition("/")
    fps = float(num) / float(den or 1) if float(den or 1) else 0
    return "%s · %dX%d · %g FPS" % (codec, s.get("width", 0), s.get("height", 0), round(fps, 2))


class Clip:
    def __init__(self, name, path, title=None, callsign=""):
        self.name = name
        self.title = title or name           # display name from roster.json
        self.callsign = callsign
        self.source = probe_source(path)
        self._store(*self._decode(path))

    @staticmethod
    def _decode(path):
        """Decode the clip frame by frame, so loading never holds it in float form.
        -> (brightness frames, 0..255 after contrast stretch; accent masks packed to 1 bit per dot)"""
        size = GH * GW * 3
        raw = []
        with subprocess.Popen(["ffmpeg", "-v", "error", "-i", path, "-vf", f"scale={GW}:{GH}:flags=area",
                               "-f", "rawvideo", "-pix_fmt", "rgb24", "-"],
                              stdout=subprocess.PIPE, bufsize=0) as p:
            while True:
                a = np.empty(size, np.uint8)
                view, n = memoryview(a), 0
                while n < size:
                    k = p.stdout.readinto(view[n:])
                    if not k:
                        break
                    n += k
                if n < size:
                    break
                raw.append(a.reshape(GH, GW, 3))
        if p.returncode or len(raw) <= XFADE:
            raise RuntimeError("could not decode %s (ffmpeg %s, %d frames)" % (path, p.returncode, len(raw)))
        # contrast stretch between the 1.5 % and 99.5 % brightness of the whole clip, from an exact histogram
        hist = np.zeros(255001, np.int64)
        for a in raw:
            v = a[..., 0].astype(np.int32) * 299 + a[..., 1].astype(np.int32) * 587 + a[..., 2].astype(np.int32) * 114
            hist += np.bincount(v.ravel(), minlength=len(hist))
        cum = np.cumsum(hist)

        def pct(q):
            x = (cum[-1] - 1) * q / 100
            i = int(x)
            a, b = np.searchsorted(cum, (i, min(i + 1, cum[-1] - 1)), side="right")
            return np.float32((a + (b - a) * (x - i)) / 255000)
        lo, hi = pct(1.5), pct(99.5)
        lums, accents = [], []
        for k in range(len(raw)):
            rgb, raw[k] = raw[k].astype(np.float32) / 255, None
            lum = rgb @ np.array([0.299, 0.587, 0.114], np.float32)
            lums.append(((lum - lo) / (hi - lo) * 255).clip(0, 255).astype(np.uint8))
            mx, mn = rgb.max(-1), rgb.min(-1)
            sat = (mx - mn) / np.maximum(mx, 1e-3)
            blue = (rgb[..., 2] >= rgb[..., 0] + 0.12) & (rgb[..., 2] >= rgb[..., 1])
            accents.append(np.packbits((sat > 0.62) & blue & (mx > 0.40)))   # hair clip, goggles, highlights
        return lums, accents

    def _store(self, lums, accents):
        self._lums, self._accents = lums, accents
        self.nbytes = sum(a.nbytes for a in lums) + sum(a.nbytes for a in accents)
        self.loop_len = len(lums) - XFADE                       # seam crossfade shortens the loop

    def frame(self, pos):
        """Float frame position in [0, loop_len) -> (lum, accent mask), crossfading the seam."""
        L = self.loop_len
        pos %= L
        i = int(pos)
        f = pos - i
        return self._lum(i) * (1 - f) + self._lum((i + 1) % L) * f, self._accent(i)

    def _lum(self, i):
        if i < XFADE:                 # head of the loop is blended with the tail past loop_len
            w = (i + 1) / (XFADE + 1)
            lum = self._lums[self.loop_len + i] * ((1 - w) / 255) + self._lums[i] * (w / 255)
            return lum.astype(np.float32)
        return self._lums[i] * np.float32(1 / 255)

    def _accent(self, i):
        if i < XFADE and (i + 1) / (XFADE + 1) <= 0.5:
            i += self.loop_len
        return np.unpackbits(self._accents[i], count=GH * GW).reshape(GH, GW).view(bool)


ROSTER = os.path.join(HERE, "roster.json")


def load_roster():
    """Animated characters: [{key, name, callsign, clip}], clip relative to this folder. Entries whose
    clip isn't here are skipped; no roster or no clips gives [] (the cast then shows BlankClip)."""
    try:
        with open(ROSTER) as f:
            entries = json.load(f)
    except (OSError, ValueError):
        return []
    return [dict(e, path=os.path.join(HERE, e["clip"])) for e in entries
            if os.path.exists(os.path.join(HERE, e.get("clip", "")))]


class BlankClip(Clip):
    """Stand-in when no clips are installed: an empty frame of dim, drifting grain (lock screen,
    screensaver and portrait panel still work, they just show NO SIGNAL)."""

    def __init__(self):
        self.name = self.title = "NO SIGNAL"
        self.callsign = ""
        self.source = "NO CLIP INSTALLED"
        n = XFADE + 48
        rng = np.random.default_rng(7)
        base = np.linspace(0.10, 0.45, GH, dtype=np.float32)[:, None] * np.ones((1, GW), np.float32)
        self._store([((base + rng.normal(0, 0.035, (GH, GW))).clip(0, 1) * 255).astype(np.uint8) for _ in range(n)],
                    [np.packbits(np.zeros((GH, GW), bool))] * n)


class Cast:
    """All roster characters on disk, one in memory. A change loads the next one from its clip in the
    background (load), both are held during the dissolve, then the old one is dropped (only)."""

    def __init__(self):
        self.entries = load_roster()
        self.clips, self.failed = {}, set()
        self.lock = threading.Lock()

    def __len__(self):
        return max(1, len(self.entries))                         # no clips: one BlankClip

    def ready(self, i):
        return i in self.clips

    def get(self, i):
        """The character's clip, loading it now if it isn't in memory."""
        c = self.clips.get(i)
        if c is None:
            if not self.entries:
                c = BlankClip()
            else:
                e = self.entries[i]
                c = Clip(e["key"], e["path"], e["name"], e.get("callsign", ""))
            with self.lock:
                c = self.clips.setdefault(i, c)
            release_memory()
        return c

    def load(self, i):
        """Load a character in the background; ready(i) turns true, or i lands in `failed`."""
        def work():
            try:
                self.get(i)
            except Exception as e:  # noqa: BLE001
                print("[futist-cast]", e, flush=True)
                self.failed.add(i)
        threading.Thread(target=work, daemon=True).start()

    def only(self, i):
        """Drop every character but this one."""
        with self.lock:
            for k in [k for k in self.clips if k != i]:
                del self.clips[k]
        release_memory()

    def pick(self, rnd, avoid):
        """A random other character whose clip loads, or None when there is no other."""
        others = [i for i in range(len(self.entries)) if i != avoid and i not in self.failed]
        return rnd.choice(others) if others else None


def release_memory():
    """Give freed clip memory back to the system; glibc otherwise keeps it for reuse."""
    try:
        ctypes.CDLL("libc.so.6").malloc_trim(0)
    except (OSError, AttributeError):
        pass                                                     # not glibc


# --------------------------------------------------------------------------- renderer

class Renderer:
    def __init__(self, clips, mode="dark", seed=7):
        self.clips = clips
        self.rnd = random.Random(seed)
        blk = np.random.default_rng(seed).random((GH // 5 + 1, GW // 5 + 1), dtype=np.float32)
        self.noise = blk.repeat(5, 0).repeat(5, 1)[:GH, :GW]      # 10px blocks for the subject dissolve
        self.scan = np.ones((H, 1, 1), np.float32)
        self.scan[1::4] = 0.88                                  # faint scanlines every 4th row
        self.set_mode(mode)

    def set_mode(self, mode):
        self.pal = load_palette(mode)

    def render(self, st):
        """st: dict with clip, pos, (next_clip, next_pos, trans), glitch, flash, rgbsplit."""
        p = self.pal
        lum, acc = st["clip"].frame(st["pos"])
        trans = st.get("trans", 0.0)
        if trans > 0 and st.get("next_clip") is not None:
            lum2, acc2 = st["next_clip"].frame(st["next_pos"])
            m = self.noise < trans                              # dithered dissolve between subjects
            lum = np.where(m, lum2, lum)
            acc = np.where(m, acc2, acc)
        g = max(st.get("glitch", 0.0), math.sin(math.pi * trans) if trans > 0 else 0.0)

        lum = lum ** p["gamma"] + st.get("flash", 0.0) * 0.18
        if g > 0.04:
            lum, acc = self._tear(lum, acc, g)

        idx = np.floor(lum * 4 + THRESH - 0.5).clip(0, 4).astype(np.uint8)
        if g > 0.35:
            idx = self._blocks(idx, g)
        img = p["lut"][idx]
        img[acc] = p["accent_u8"]

        img = img.repeat(CELL, 0).repeat(CELL, 1)               # back to panel pixels
        k = int(round(st.get("rgbsplit", 0.0) * 7))
        if k:
            img[..., 0] = np.roll(img[..., 0], k, axis=1)
            img[..., 2] = np.roll(img[..., 2], -k, axis=1)
        img = (img * self.scan).astype(np.uint8)
        return img

    def _tear(self, lum, acc, g):
        lum, acc = lum.copy(), acc.copy()
        rnd = self.rnd
        for _ in range(int(2 + 7 * g)):
            y = rnd.randrange(GH)
            h = rnd.randint(1, int(3 + 14 * g))
            dx = int(rnd.choice((-1, 1)) * rnd.uniform(0.3, 1.0) * 34 * g)
            lum[y:y + h] = np.roll(lum[y:y + h], dx, axis=1)
            acc[y:y + h] = np.roll(acc[y:y + h], dx, axis=1)
        return lum, acc

    def _blocks(self, idx, g):
        idx = idx.copy()
        rnd = self.rnd
        for _ in range(rnd.randint(1, 1 + int(3 * g))):
            bw, bh = rnd.randint(12, 70), rnd.randint(4, 26)
            x, y = rnd.randrange(GW - bw), rnd.randrange(GH - bh)
            if rnd.random() < 0.5:
                idx[y:y + bh, x:x + bw] = 4 - idx[y:y + bh, x:x + bw]          # inverted block
            else:
                sx, sy = rnd.randrange(GW - bw), rnd.randrange(GH - bh)        # displaced copy
                idx[y:y + bh, x:x + bw] = idx[sy:sy + bh, sx:sx + bw]
        return idx


# --------------------------------------------------------------------------- overlay

def text(cr, x, y, s, size, color, font=MONO, bold=False, spacing=0.0, anchor="left", alpha=1.0, italic=False):
    cr.select_font_face(font, cairo.FONT_SLANT_ITALIC if italic else cairo.FONT_SLANT_NORMAL,
                        cairo.FONT_WEIGHT_BOLD if bold else cairo.FONT_WEIGHT_NORMAL)
    cr.set_font_size(size)
    cr.set_source_rgba(*color[:3], alpha)
    widths = [cr.text_extents(ch).x_advance for ch in s]
    total = sum(widths) + spacing * max(len(s) - 1, 0)
    if anchor == "right":
        x -= total
    for ch, w in zip(s, widths):
        cr.move_to(x, y)
        cr.show_text(ch)
        x += w + spacing
    return total


def box(cr, x, y, w, h, color, alpha=1.0):
    cr.set_source_rgba(*color[:3], alpha)
    cr.rectangle(x, y, w, h)
    cr.fill()


def line(cr, x1, y1, x2, y2, color, width=1.0):
    cr.set_source_rgba(*color[:3], 1)
    cr.set_line_width(width)
    cr.move_to(x1, y1)
    cr.line_to(x2, y2)
    cr.stroke()


def draw_overlay(cr, pal, st):
    """Frame, labels and readouts on top of the dithered image (panel coordinates)."""
    face, ink, ink2, acc = pal["face"], pal["ink"], pal["ink2"], pal["accent"]
    # outer frame + corner brackets, same as the wallpaper frames
    cr.set_source_rgba(*pal["line"][:3], 1)
    cr.set_line_width(1)
    cr.rectangle(0.5, 0.5, W - 1, H - 1)
    cr.stroke()
    b, o = 14, 6
    for cx, cy, dx, dy in ((o, o, 1, 1), (W - o, o, -1, 1), (o, H - o, 1, -1), (W - o, H - o, -1, -1)):
        line(cr, cx, cy + 0.5 * dy, cx + b * dx, cy + 0.5 * dy, ink2, 1.2)
        line(cr, cx + 0.5 * dx, cy, cx + 0.5 * dx, cy + b * dy, ink2, 1.2)

    subj = st["subject"]
    # title tab, top-left
    box(cr, 16, 14, 232, 26, face)
    text(cr, 26, 31, "FIG. %02d // %s" % (st.get("fig", 1), subj.upper()), 10.5, ink2, bold=True, spacing=1.2)
    # frame counter, top-right
    box(cr, W - 150, 14, 134, 26, face)
    text(cr, W - 26, 31, "F %03d / %03d" % (st["frame"], st["frames"]), 10, ink2, anchor="right", spacing=0.8)

    # caption block, bottom-left
    x, y, bw, bh = 16, H - 106, 270, 90
    box(cr, x, y, bw, bh, face)
    line(cr, x, y + 0.5, x + bw, y + 0.5, pal["line"])
    e = st.get("energy", 0.0)
    meter = "".join("#" if i < round(e * 12) else "." for i in range(12))
    rows = [
        ("SOURCE", st.get("source", "")),                 # from the clip file (Clip.source)
        ("DITHER", "BAYER 4X4 · 5 TONES · %dPX" % CELL),
        ("RATE  ", "%.2fX  LOOP %02d" % (st.get("rate", 1.0), st.get("loops", 0))),
        ("SIGNAL", meter + ("  IDLE" if st.get("idle") else "")),
    ]
    for k, (a, v) in enumerate(rows):
        text(cr, x + 10, y + 22 + k * 17, a + " · " + v, 10, ink2 if k < 3 else ink)

    # accent side tab, bottom-right (like the wallpaper orb panel)
    tx, ty = W - 46, H - 250
    box(cr, tx, ty, 30, 220, acc)
    cr.save()
    cr.translate(tx + 20, ty + 205)
    cr.rotate(-math.pi / 2)
    text(cr, 0, 0, "FUTIST // " + HOST_LABEL, 12, pal["on_accent"], font=MONO, bold=True, spacing=1.5)
    cr.restore()
    # beat tick marks on the tab edge
    pulse = st.get("pulse", 0.0)
    if pulse > 0.05:
        box(cr, tx - 6, ty, 3, 220 * min(1.0, pulse), acc)


def compose(renderer, st):
    """Render one full panel frame into a cairo RGB24 surface (used by the player and tests)."""
    img = renderer.render(st)
    buf = np.empty((H, W, 4), np.uint8)
    buf[..., 0], buf[..., 1], buf[..., 2], buf[..., 3] = img[..., 2], img[..., 1], img[..., 0], 255
    surf = cairo.ImageSurface.create_for_data(memoryview(buf), cairo.FORMAT_RGB24, W, H, W * 4)
    cr = cairo.Context(surf)
    draw_overlay(cr, renderer.pal, st)
    surf.flush()
    return surf, buf
