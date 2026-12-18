#!/usr/bin/env python3
"""Futist wallpapers: a light and a dark 1920x1080 HUD board in the Futist palette.

Draws a grid of thin frames with corner brackets and figure labels, an FUTIST
wordmark, a frame for the live portrait panel and some static figures. The empty frames are
where Noctalia's desktop widgets sit (see panels.json, written next to this file).

Run:  python3 ~/.config/noctalia/futist/make-wallpapers.py
Out:  ~/Pictures/Wallpapers/Futist/{light,dark}/futist.png
"""
import json
import math
import os
import random

import sys

import cairo

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import futistconf  # noqa: E402

W, H = 1920, 1080
HERE = os.path.dirname(os.path.abspath(__file__))
# the active Noctalia scheme, resolved by futist/colors/resolve.py; Futist.json only before it first runs
PALETTE = next(p for p in (os.path.expanduser("~/.local/state/futist/palette.json"),
                           os.path.expanduser("~/.config/noctalia/palettes/Futist.json")) if os.path.exists(p))
OUT = os.path.expanduser("~/Pictures/Wallpapers/Futist")
MONO = "IBM Plex Mono"
SANS = "IBM Plex Sans"

# Frames (x, y, w, h). The bar covers the top 35 px.
PANELS = {
    "orb":      (40, 128, 560, 760),   # live portrait panel (portrait/futist-portrait.py)
    "scope":    (630, 128, 380, 380),  # radial audio visualizer widget
    "clock":    (1040, 128, 420, 380), # clock + date widgets
    "media":    (1490, 128, 390, 380), # now playing widget
    "wave":     (630, 538, 830, 220),  # audio bars widget
    "system":   (1490, 538, 390, 350), # cpu / gpu / ram graphs
    "spectrum": (630, 788, 830, 100),  # static frequency ruler
}
LABELS = {
    "orb":      ("FIG. 01", "SUBJECT · IDLE LOOP"),
    "scope":    ("FIG. 02", "STEREO · RADIAL SCOPE"),
    "clock":    ("FIG. 03", "TIME · LEDGER"),
    "media":    ("FIG. 04", "NOW PLAYING"),
    "wave":     ("FIG. 05", "WAVEFORM · CONTOUR"),
    "system":   ("FIG. 06", "SYSTEM · LOAD"),
    "spectrum": ("FIG. 07", "SPECTRUM · RULER"),
}


def rgb(hexstr, a=1.0):
    h = hexstr.lstrip("#")
    return tuple(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)) + (a,)


def mix(c1, c2, t):
    return tuple(c1[i] * (1 - t) + c2[i] * t for i in range(3)) + (1.0,)


def text(cr, x, y, s, size, color, font=MONO, weight=cairo.FONT_WEIGHT_NORMAL, spacing=0.0, anchor="left"):
    cr.select_font_face(font, cairo.FONT_SLANT_NORMAL, weight)
    cr.set_font_size(size)
    cr.set_source_rgba(*color)
    widths = [cr.text_extents(ch).x_advance for ch in s]
    total = sum(widths) + spacing * max(len(s) - 1, 0)
    if anchor == "right":
        x -= total
    elif anchor == "center":
        x -= total / 2
    for ch, w in zip(s, widths):
        cr.move_to(x, y)
        cr.show_text(ch)
        x += w + spacing
    return total


def line(cr, x1, y1, x2, y2, color, width=1.0):
    cr.set_source_rgba(*color)
    cr.set_line_width(width)
    cr.move_to(x1, y1)
    cr.line_to(x2, y2)
    cr.stroke()


def frame(cr, rect, p, label):
    x, y, w, h = rect
    # panel face, a touch lighter (light) / darker (dark) than the board
    cr.set_source_rgba(*p["face"])
    cr.rectangle(x, y, w, h)
    cr.fill()
    cr.set_source_rgba(*p["line"])
    cr.set_line_width(1)
    cr.rectangle(x + 0.5, y + 0.5, w - 1, h - 1)
    cr.stroke()
    # corner brackets just inside the frame
    b, o = 14, 6
    for cx, cy, dx, dy in ((x + o, y + o, 1, 1), (x + w - o, y + o, -1, 1),
                           (x + o, y + h - o, 1, -1), (x + w - o, y + h - o, -1, -1)):
        line(cr, cx, cy + 0.5 * dy, cx + b * dx, cy + 0.5 * dy, p["ink2"], 1.2)
        line(cr, cx + 0.5 * dx, cy, cx + 0.5 * dx, cy + b * dy, p["ink2"], 1.2)
    fig, name = label
    text(cr, x + 26, y + 30, fig + " // " + name, 10.5, p["ink2"], weight=cairo.FONT_WEIGHT_BOLD, spacing=1.2)


def grain(cr, p, seed):
    tile = cairo.ImageSurface(cairo.FORMAT_ARGB32, 256, 256)
    tcr = cairo.Context(tile)
    rnd = random.Random(seed)
    r, g, b, _ = p["ink"]
    for _ in range(5200):
        a = rnd.random() * p["grain"]
        tcr.set_source_rgba(r, g, b, a)
        tcr.rectangle(rnd.randrange(256), rnd.randrange(256), 1, 1)
        tcr.fill()
    pat = cairo.SurfacePattern(tile)
    pat.set_extend(cairo.EXTEND_REPEAT)
    cr.set_source(pat)
    cr.paint()


def standby(cr, rect, p):
    """Placeholder under the live portrait panel (portrait/futist-portrait.py draws over this frame)."""
    x0, y0, w, h = rect
    cx, cy = x0 + w / 2, y0 + h / 2
    line(cr, cx - 18, cy, cx + 18, cy, p["line"], 1)
    line(cr, cx, cy - 18, cx, cy + 18, p["line"], 1)
    text(cr, cx, cy + 44, "NO SIGNAL", 11, p["ink2"], weight=cairo.FONT_WEIGHT_BOLD, spacing=2.5, anchor="center")
    text(cr, cx, cy + 64, "FUTIST-PORTRAIT.SERVICE", 9.5, p["ink2"], anchor="center")


def spectrum(cr, rect, p):
    x0, y0, w, h = rect
    base = y0 + h - 26
    left, right = x0 + 60, x0 + w - 30
    line(cr, left, base, right, base, p["line"], 1)
    freqs = [20, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000]
    lo, hi = math.log10(20), math.log10(20000)
    for f in range(20, 20001):
        lg = math.log10(f)
        frac = (lg - lo) / (hi - lo)
        xx = left + frac * (right - left)
        if f in freqs:
            line(cr, xx, base, xx, base - 10, p["ink2"], 1)
            lab = ("%dK" % (f // 1000)) if f >= 1000 else str(f)
            text(cr, xx, base + 15, lab, 9, p["ink2"], anchor="center")
        elif (f < 100 and f % 10 == 0) or (100 <= f < 1000 and f % 100 == 0) or (f >= 1000 and f % 1000 == 0):
            line(cr, xx, base, xx, base - 5, p["line"], 1)
    # soft response curve
    cr.new_path()
    cr.set_source_rgba(*p["accent2"])
    cr.set_line_width(1.4)
    for k in range(0, 201):
        frac = k / 200
        xx = left + frac * (right - left)
        yy = base - 14 - 26 * (0.6 + 0.4 * math.sin(frac * 11) * math.exp(-frac * 1.2)) * (1 - frac * 0.7)
        if k == 0:
            cr.move_to(xx, yy)
        else:
            cr.line_to(xx, yy)
    cr.stroke()
    text(cr, x0 + 26, base - 2, "dB", 9, p["ink2"])


def scope_rings(cr, rect, p):
    """Static rings behind the radial visualizer widget."""
    x0, y0, w, h = rect
    cx, cy = x0 + w / 2, y0 + h / 2 + 10
    for r in (60, 100, 140):
        cr.set_source_rgba(*p["line"])
        cr.set_line_width(1)
        cr.new_sub_path()
        cr.arc(cx, cy, r, 0, math.tau)
        cr.stroke()
    for k in range(120):
        a = k / 120 * math.tau
        r1, r2 = 150, 150 + (8 if k % 10 == 0 else 4)
        line(cr, cx + math.cos(a) * r1, cy + math.sin(a) * r1, cx + math.cos(a) * r2, cy + math.sin(a) * r2,
             p["ink2"] if k % 10 == 0 else p["line"], 1)
    for k, s in enumerate(["CORRELATION", "WIDTH", "BALANCE"]):
        text(cr, x0 + 26 + k * 115, y0 + h - 22, s, 8.5, p["ink2"], spacing=0.8)


def monitor_name():
    """Current output name (it changes with the GPU port the cable is in)."""
    try:
        import subprocess
        mons = json.loads(subprocess.run(["hyprctl", "-j", "monitors"], capture_output=True, timeout=2).stdout)
        return mons[0]["name"]
    except Exception:
        return "DISPLAY"


def board(variant, pal):
    dark = variant == "dark"
    c = pal[variant]
    surface, face = rgb(c["surface"]), rgb(c["surface_container"])
    ink, ink2 = rgb(c["on_surface"]), rgb(c["on_surface_variant"])
    p = {
        "dark": dark,
        "bg": surface,
        "face": face if not dark else rgb(c.get("panel", "#121419")),
        "line": rgb(c["outline_variant"]),
        "ink": ink,
        "ink2": ink2,
        "accent": rgb(c["primary"]),
        "on_accent": rgb(c["on_primary"]),
        "accent2": rgb(c["tertiary"]),
        "tone1": mix(rgb(c["surface_container"]), rgb(c["tertiary"]), 0.55),
        "tone2": rgb(c["secondary"]),
        "tone3": mix(rgb(c["secondary"]), ink, 0.55),
        "grain": 0.10 if not dark else 0.07,
    }
    surf = cairo.ImageSurface(cairo.FORMAT_RGB24, W, H)
    cr = cairo.Context(surf)
    cr.set_source_rgba(*p["bg"])
    cr.paint()
    grain(cr, p, 3)

    # faint dot grid
    cr.set_source_rgba(*p["line"][:3], 0.55)
    for gx in range(40, W - 39, 30):
        for gy in range(128, H - 60, 30):
            cr.rectangle(gx, gy, 1, 1)
    cr.fill()

    # header: wordmark left, track-style info right
    text(cr, 40, 96, "FUTIST", 30, p["ink"], font=SANS, weight=cairo.FONT_WEIGHT_BOLD, spacing=14)
    text(cr, W - 40, 82, futistconf.label("identity.host") + " // HYPRLAND", 13, p["ink"], font=SANS, weight=cairo.FONT_WEIGHT_BOLD, anchor="right", spacing=0.6)
    text(cr, W - 40, 100, monitor_name() + " · 1920X1080 @ 60 · " + ("NIGHT" if dark else "DAY") + " MODE",
         10, p["ink2"], anchor="right", spacing=0.4)
    line(cr, 40, 112, W - 40, 112, p["line"], 1)

    for key, rect in PANELS.items():
        frame(cr, rect, p, LABELS[key])
    standby(cr, PANELS["orb"], p)
    scope_rings(cr, PANELS["scope"], p)
    spectrum(cr, PANELS["spectrum"], p)

    # footer: progress line, ledger-style readout
    y = 948
    line(cr, 40, y, W - 40, y, p["line"], 1)
    line(cr, 40, y, 40 + (W - 80) * 0.42, y, p["ink"], 2)
    entries = [("NO.", "0161"), ("BAND", "LOW · MID · HIGH"), ("SESSION", "UWSM"), ("SHELL", "NOCTALIA"),
               ("GPU", futistconf.label("hardware.gpu_label")), ("CPU", futistconf.label("hardware.cpu_label"))]
    x = 40
    for k, (a, b) in enumerate(entries):
        text(cr, x, y + 30, a, 9, p["ink2"], spacing=1)
        text(cr, x, y + 48, b, 11, p["ink"], weight=cairo.FONT_WEIGHT_BOLD)
        x += 300
    text(cr, W - 40, H - 34, "4 BARS 43   L17 M10 H16", 10, p["ink2"], anchor="right", spacing=0.6)

    out_dir = os.path.join(OUT, variant)
    os.makedirs(out_dir, exist_ok=True)
    path = os.path.join(out_dir, "futist.png")
    surf.write_to_png(path)
    return path


def main():
    with open(PALETTE) as f:
        pal = json.load(f)
    for v in ("light", "dark"):
        print(board(v, pal))
    with open(os.path.join(HERE, "panels.json"), "w") as f:
        json.dump(PANELS, f, indent=2)


if __name__ == "__main__":
    main()
