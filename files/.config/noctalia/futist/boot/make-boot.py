#!/usr/bin/env python3
"""Futist boot splash assets: "HUD link" sequence.

A flat, angular heads-up display: slanted panels slide in from the edges, the
character from the portrait roster floats on the right with its background removed
(see cutout.py; a random roster character each boot), a segmented speed gauge fills
with boot progress, and short glitch bursts slice the headline and the character.
Everything is drawn here from scratch (shapes, type, layout).

Renders every image futist/futist.script uses into futist/. Designed for 1920x1080;
the script scales to the real screen. Run: python3 make-boot.py
"""
import functools
import io
import json
import math
import os
import random
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import futistconf  # noqa: E402  (~/.config/futist/futist.toml)

import cairo
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.environ.get("FUTIST_BOOT_OUT") or os.path.join(HERE, "futist")   # override for previews
os.makedirs(OUT, exist_ok=True)


def clear(keys=None):
    """Remove old assets: all of them, or only those of the given character keys (char-K-*, *-K.png)."""
    for f in os.listdir(OUT):
        if f.endswith(".png") and (keys is None or any(f.startswith("char-%s-" % k) or f.endswith("-%s.png" % k)
                                                       for k in keys)):
            os.remove(os.path.join(OUT, f))

# Every roster character has her own Futist theme ("theme" in portrait/roster.json). Her whole splash is
# drawn in that theme's dark colours; shared assets get her key as a suffix (bg-C.png), her own frames
# are char-C-*.png. The boot script picks one character at random and loads her set.
PALETTES = os.path.expanduser("~/.config/noctalia/palettes")
hx = lambda h: tuple(int(h.lstrip("#")[i:i + 2], 16) / 255 for i in (0, 2, 4))
SUFFIX = ""


def set_theme(name, key):
    """Point the colour globals at a theme's dark palette and name the shared assets after `key`."""
    global BG, ACC, SEC, TER, INK, DIM, WARM, SUFFIX, rng
    pal = json.load(open(os.path.join(PALETTES, name + ".json")))["dark"]
    BG = hx(pal["surface"])
    ACC = hx(pal["primary"])
    SEC = hx(pal["secondary"])
    TER = hx(pal["tertiary"])
    INK = hx(pal["on_surface"])
    DIM = hx(pal["on_surface_variant"])
    WARM = hx(pal.get("warm") or pal.get("terminal", {}).get("normal", {}).get("yellow", "#d6b46a"))
    SUFFIX = "-" + key
    rng = random.Random(42)          # same layout and noise for every theme


def out(name):
    """Output path; shared assets (everything but char-*) carry the current character's key."""
    if name.endswith(".png") and not name.startswith("char-"):
        name = name[:-4] + SUFFIX + ".png"
    return os.path.join(OUT, name)


RED = (1.0, 0.25, 0.35)
CYAN = (0.25, 0.95, 1.0)
W, H = 1920, 1080
SLANT = 0.26                      # x shift per y unit for every slanted shape
MONO = "IBM Plex Mono"
COND = "IBM Plex Sans Condensed"
rng = random.Random(42)


# ------------------------------------------------------------------ helpers
def surface(w, h):
    s = cairo.ImageSurface(cairo.FORMAT_ARGB32, int(w), int(h))
    return s, cairo.Context(s)


def save(s, name, colors=64):
    b = io.BytesIO()
    s.write_to_png(b)
    b.seek(0)
    im = Image.open(b).convert("RGBA")
    if colors:
        im = im.quantize(colors=colors, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.NONE)
    im.save(out(name), optimize=True)


def font(cr, family, size, bold=False, italic=False):
    cr.select_font_face(family, cairo.FONT_SLANT_ITALIC if italic else cairo.FONT_SLANT_NORMAL,
                        cairo.FONT_WEIGHT_BOLD if bold else cairo.FONT_WEIGHT_NORMAL)
    cr.set_font_size(size)


def text(cr, x, y, s, size, color, family=MONO, bold=False, italic=False, spacing=0.0, alpha=1.0, anchor="left"):
    font(cr, family, size, bold, italic)
    width = sum(cr.text_extents(ch).x_advance + spacing for ch in s) - spacing
    if anchor == "right":
        x -= width
    elif anchor == "center":
        x -= width / 2
    cr.set_source_rgba(*color, alpha)
    for ch in s:
        cr.move_to(x, y)
        cr.show_text(ch)
        x += cr.text_extents(ch).x_advance + spacing
    return width


def para(cr, x, y, w, h):
    """Slanted parallelogram, top edge shifted right by h*SLANT."""
    d = h * SLANT
    cr.move_to(x + d, y)
    cr.line_to(x + w + d, y)
    cr.line_to(x + w, y + h)
    cr.line_to(x, y + h)
    cr.close_path()


def strips(s, name, n):
    """Cut an image into n horizontal strips (for glitch slicing)."""
    b = io.BytesIO()
    s.write_to_png(b)
    b.seek(0)
    im = Image.open(b).convert("RGBA")
    h = im.height
    edges = [round(i * h / n) for i in range(n + 1)]
    for i in range(n):
        part = im.crop((0, edges[i], im.width, edges[i + 1]))
        part.quantize(colors=64, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.NONE).save(
            out("%s-%02d.png" % (name, i)), optimize=True)
    return edges


def tint_copy(s, color, alpha):
    """Same alpha shape, flat colour (for the colour-split ghosts)."""
    w, h = s.get_width(), s.get_height()
    o, cr = surface(w, h)
    cr.set_source_rgba(*color, alpha)
    cr.mask_surface(s, 0, 0)
    return o


# ------------------------------------------------------------------ layout (design px)
LAYOUT = {}


def background():
    s, cr = surface(W, H)
    cr.set_source_rgb(*BG)
    cr.paint()
    g = cairo.LinearGradient(0, 0, W, H)
    g.add_color_stop_rgba(0, *ACC, 0.07)
    g.add_color_stop_rgba(0.5, *ACC, 0.0)
    g.add_color_stop_rgba(1, *SEC, 0.05)
    cr.set_source(g)
    cr.paint()
    # dot grid
    cr.set_source_rgba(*TER, 0.10)
    for y in range(40, H, 40):
        for x in range(40, W, 40):
            cr.rectangle(x, y, 1.5, 1.5)
    cr.fill()
    # slanted stripe band behind the headline
    cr.save()
    para(cr, -200, 300, 1500, 300)
    cr.clip()
    cr.set_source_rgba(*ACC, 0.07)
    cr.set_line_width(1)
    for x in range(-600, 2000, 14):
        cr.move_to(x, 600); cr.line_to(x + 300 * SLANT, 300)
    cr.stroke()
    cr.restore()
    # vignette
    g = cairo.RadialGradient(W / 2, H / 2, 300, W / 2, H / 2, 1250)
    g.add_color_stop_rgba(0, 0, 0, 0, 0)
    g.add_color_stop_rgba(1, 0, 0, 0, 0.55)
    cr.set_source(g)
    cr.paint()
    save(s, "bg.png", 96)


def scanlines():
    s, cr = surface(W, H)
    cr.set_source_rgba(0, 0, 0, 0.22)
    for y in range(0, H, 3):
        cr.rectangle(0, y, W, 1)
    cr.fill()
    save(s, "scan.png", 4)


@functools.lru_cache(None)            # the same for every character: ask the system once
def specs():
    def sh(c):
        try:
            return subprocess.run(c, shell=True, capture_output=True, text=True, timeout=5).stdout.strip()
        except Exception:
            return ""
    cpu = futistconf.label("hardware.cpu_label")
    gpu = futistconf.label("hardware.gpu_label")
    mem = sh("free -g | awk '/Mem/{print $2}'")
    kern = sh("uname -r")
    return (cpu or "CPU").upper(), (gpu or "GPU").upper(), (mem or "?") + " GB", kern


def top_rule():
    cpu, gpu, mem, kern = specs()
    s, cr = surface(W, 70)
    y = 40
    cr.set_source_rgba(*INK, 0.85)
    cr.rectangle(60, y, W - 120, 1.5)
    cr.fill()
    for x in range(60, W - 59, 40):
        cr.rectangle(x, y - (8 if (x - 60) % 200 == 0 else 4), 1.5, 8 if (x - 60) % 200 == 0 else 4)
    cr.fill()
    cr.set_source_rgba(*ACC, 1)
    para(cr, 60, y + 6, 120, 10)
    cr.fill()
    text(cr, 200, y - 14, "FUTIST // SYSTEM LINK", 13, INK, bold=True, spacing=3)
    text(cr, W - 60, y - 14, "%s  .  %s %s  .  HYPRLAND" % (futistconf.label("identity.host"), futistconf.detect_distro(), kern.split("-")[0]), 12, DIM, spacing=2,
         anchor="right")
    text(cr, 200, y + 22, "CPU %s   GPU %s   MEM %s" % (cpu, gpu, mem), 11, DIM, spacing=1.6, alpha=0.8)
    save(s, "rule-top.png", 32)
    LAYOUT["rule_top_y"] = 50


def bottom_rule():
    s, cr = surface(W, 60)
    y = 20
    cr.set_source_rgba(*INK, 0.6)
    cr.rectangle(60, y, W - 120, 1)
    cr.fill()
    cr.set_source_rgba(*WARM, 1)
    para(cr, W - 180, y - 12, 120, 8)
    cr.fill()
    text(cr, 60, y + 24, "STATE: BOOT    INPUT: STANDBY    ROUTE: KERNEL > INITRD > ROOT > SESSION", 11, DIM,
         spacing=1.8)
    text(cr, W - 60, y + 24, "FUT-%04X" % rng.randrange(65536), 11, DIM, spacing=2, anchor="right")
    save(s, "rule-bottom.png", 32)
    LAYOUT["rule_bottom_y"] = 1000


HEAD_X, HEAD_Y, HEAD_W, HEAD_H = 110, 330, 940, 210


def headline():
    """Accent parallelogram with FUTIST knocked out; split into strips. Plus colour-split ghosts."""
    pad = int(HEAD_H * SLANT) + 4
    s, cr = surface(HEAD_W + pad, HEAD_H)
    cr.set_source_rgba(*ACC, 1)
    para(cr, 0, 0, HEAD_W, HEAD_H)
    cr.fill()
    # knock out the word
    cr.set_operator(cairo.OPERATOR_CLEAR)
    font(cr, COND, 200, bold=True, italic=True)
    cr.move_to(70, HEAD_H - 28)
    cr.show_text("FUTIST")
    cr.set_operator(cairo.OPERATOR_OVER)
    # corner tags
    cr.set_source_rgba(*BG, 1)
    text(cr, HEAD_W - 40, 34, "01", 22, BG, family=COND, bold=True, italic=True, anchor="right")
    text(cr, HEAD_W - 70, HEAD_H - 22, "SYS/LINK", 13, BG, bold=True, spacing=3, anchor="right")
    cr.set_source_rgba(*BG, 1)
    cr.rectangle(HEAD_W - 160, 46, 120, 3)
    cr.fill()
    edges = strips(s, "head", 7)
    LAYOUT["head_strips"] = edges
    # ghosts: the word only, in red and cyan
    g, gc = surface(HEAD_W + pad, HEAD_H)
    font(gc, COND, 200, bold=True, italic=True)
    gc.set_source_rgba(1, 1, 1, 1)
    gc.move_to(70, HEAD_H - 28)
    gc.show_text("FUTIST")
    para(gc, 0, 0, HEAD_W, 6)
    gc.fill()
    save(tint_copy(g, RED, 0.75), "head-red.png", 8)
    save(tint_copy(g, CYAN, 0.75), "head-cyan.png", 8)


def subbar():
    w, h = 820, 46
    pad = int(h * SLANT) + 4
    s, cr = surface(w + pad, h)
    cr.set_source_rgba(*INK, 0.9)
    cr.set_line_width(1.5)
    para(cr, 1, 1, w - 2, h - 2)
    cr.stroke()
    cr.set_source_rgba(*WARM, 1)
    para(cr, 1, 1, 46, h - 2)
    cr.fill()
    text(cr, 70, 30, "BOOT SEQUENCE  //  LINKING SUBSYSTEMS", 17, INK, family=COND, bold=True, italic=True,
         spacing=2.5)
    text(cr, w - 20, 30, ">>>", 17, ACC, family=COND, bold=True, italic=True, anchor="right")
    save(s, "subbar.png", 32)


CHAR_X, CHAR_Y, CHAR_SCALE = 1230, 110, 1.16      # floating character (roster clip, cut out)
CHAR_FRAMES, CHAR_STRIDE = 30, 4                  # every 4th frame of the 24 fps loop -> 6 fps
GLITCHES = 4
PORTRAIT = os.path.expanduser("~/.config/noctalia/futist/portrait")
CACHE = os.path.expanduser("~/.cache/futist-boot")


def character(e):
    """One roster character with its background removed (cutout.py), floating: dithered fade at the
    bottom and left edge, accent rim, scanlines. Plus glitched variants, a cyan ghost and a name tag.
    Files are prefixed char-<key>-; the script picks one character at random each boot."""
    key = e["key"]
    mask = os.path.join(CACHE, key + "-mask.npy")
    if not os.path.exists(mask):
        sys.exit("missing %s: run cutout.py with ComfyUI's python first" % mask)
    masks = np.load(mask)
    n, h, w = masks.shape
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", os.path.join(PORTRAIT, e["clip"]),
                          "-f", "rawvideo", "-pix_fmt", "rgb24", "-"], check=True, capture_output=True).stdout
    frames = np.frombuffer(raw, np.uint8).reshape(-1, h, w, 3)
    # optional per-character nudge, design px ("boot_offset": [dx, dy] in roster.json), for clips where the
    # figure sits away from the usual spot (e.g. small and low in the frame); applied to the source frames
    # so the dissolve still follows the figure
    dx, dy = e.get("boot_offset", (0, 0))
    sx, sy = round(dx / CHAR_SCALE), round(dy / CHAR_SCALE)
    if sx or sy:
        def shift(a):
            o = np.zeros_like(a)
            ys, yd = (slice(-sy, None), slice(0, sy)) if sy < 0 else (slice(0, h - sy), slice(sy, None))
            xs, xd = (slice(-sx, None), slice(0, sx)) if sx < 0 else (slice(0, w - sx), slice(sx, None))
            o[:, yd, xd] = a[:, ys, xs]
            return o
        masks, frames = shift(masks), shift(frames)
    # optional per-character size ("boot_scale" in roster.json): enlarge her around the top of her head,
    # so the head stays put and the body grows towards the others' size
    z = float(e.get("boot_scale", 1))
    if z != 1:
        fig = (masks[::8] > 128).mean(0)
        top = int(np.nonzero(fig.max(1) > 0.02)[0][0])
        band = fig[top:top + 120]
        px, py = float((band.sum(0) * np.arange(w)).sum() / band.sum()), float(top)
        aff = (1 / z, 0, px - px / z, 0, 1 / z, py - py / z)
        masks = np.stack([np.asarray(Image.fromarray(m).transform((w, h), Image.AFFINE, aff, Image.BILINEAR))
                          for m in masks])
        frames = np.stack([np.asarray(Image.fromarray(f).transform((w, h), Image.AFFINE, aff, Image.BICUBIC))
                           for f in frames])
    W2, H2 = int(w * CHAR_SCALE) // 2 * 2, int(h * CHAR_SCALE) // 2 * 2
    bayer = (np.array([[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]], np.float32) + 0.5) / 16
    cell = 3
    gh, gw = H2 // cell + 1, W2 // cell + 1
    th = np.tile(bayer, (gh // 4 + 1, gw // 4 + 1))[:gh, :gw].repeat(cell, 0).repeat(cell, 1)[:H2, :W2]
    yy, xx = np.mgrid[0:H2, 0:W2].astype(np.float32)
    # dissolve towards the bottom of the figure itself (not the canvas), so cut-off figures float too
    cover = (masks[::8] > 128).mean(0).max(1)                  # per source row, how much is figure
    rows = np.nonzero(cover > 0.02)[0]
    top, bot = (rows[0], rows[-1]) if len(rows) else (0, h - 1)
    top, bot = top * CHAR_SCALE, min(H2 * 0.97, (bot + 1) * CHAR_SCALE)
    span = max(60.0, (bot - top) * 0.30)
    fade = np.clip((bot - yy) / span, 0, 1) * np.clip((xx - 4) / (W2 * 0.10), 0, 1)
    scan = np.ones((H2, 1), np.float32)
    scan[::3] = 0.78
    acc = np.array([v * 255 for v in ACC], np.float32)

    def build(i):
        rgb = np.asarray(Image.fromarray(frames[i]).resize((W2, H2), Image.LANCZOS), np.float32)
        a = np.asarray(Image.fromarray(masks[i]).resize((W2, H2), Image.BILINEAR), np.float32) / 255
        solid = (a * fade) > th                                   # dithered dissolve at the edges
        core = (a > 0.5)
        # accent rim: mask pixels whose right/up neighbour is background
        rim = core & ~(np.roll(core, -3, 1) & np.roll(core, 3, 0))
        rgb = rgb * scan[..., None]
        rgb[rim] = rgb[rim] * 0.35 + acc * 0.65
        out = np.zeros((H2, W2, 4), np.uint8)
        out[..., :3] = rgb.clip(0, 255)
        out[..., 3] = np.where(solid, 255, 0)
        return out

    def save_rgba(arr, name, colors=64):
        Image.fromarray(arr).quantize(colors=colors, method=Image.Quantize.FASTOCTREE,
                                      dither=Image.Dither.NONE).save(out(name), optimize=True)

    picks = [(k * CHAR_STRIDE) % (n - 1) for k in range(CHAR_FRAMES)]
    base = []
    for k, i in enumerate(picks):
        arr = build(i)
        base.append(arr)
        save_rgba(arr, "char-%s-%02d.png" % (key, k))
    # glitched variants: torn rows, displaced blocks, colour split
    g = random.Random(7)
    for k in range(GLITCHES):
        arr = base[g.randrange(len(base))].copy()
        for _ in range(9):
            y = g.randrange(H2 - 40)
            hh = g.randint(4, 38)
            arr[y:y + hh] = np.roll(arr[y:y + hh], g.choice((-1, 1)) * g.randint(10, 70), axis=1)
        for _ in range(3):
            bw, bh = g.randint(40, 200), g.randint(10, 50)
            x, y = g.randrange(W2 - bw), g.randrange(H2 - bh)
            sx, sy = g.randrange(W2 - bw), g.randrange(H2 - bh)
            arr[y:y + bh, x:x + bw] = arr[sy:sy + bh, sx:sx + bw]
        sh = g.randint(5, 10)
        arr[..., 0] = np.roll(arr[..., 0], sh, axis=1)
        arr[..., 2] = np.roll(arr[..., 2], -sh, axis=1)
        save_rgba(arr, "char-%s-glitch-%d.png" % (key, k))
    ghost = np.zeros((H2, W2, 4), np.uint8)
    ghost[..., :3] = (np.array(CYAN) * 255).astype(np.uint8)
    ghost[..., 3] = (base[0][..., 3] > 0) * 110
    save_rgba(ghost, "char-%s-ghost.png" % key, 4)
    LAYOUT["char_size"] = (W2, H2)
    name_tag(e)


def name_tag(e):
    """Name and callsign with a leader line pointing at the character."""
    s, cr = surface(330, 70)
    cr.set_source_rgba(*INK, 0.6)
    cr.set_line_width(1.2)
    cr.move_to(0, 60); cr.line_to(40, 22); cr.line_to(330, 22)
    cr.stroke()
    cr.set_source_rgba(*WARM, 1)
    para(cr, 46, 2, 10, 16)
    cr.fill()
    text(cr, 66, 16, e["name"].upper(), 14, INK, bold=True, spacing=3)
    text(cr, 330, 42, e.get("callsign", ""), 11, WARM, bold=True, spacing=2.2, anchor="right")
    text(cr, 66, 42, "PILOT  //", 10, DIM, spacing=1.8)
    save(s, "char-%s-tag.png" % e["key"], 16)


def hud_brackets():
    """Target-lock corners, a label tag and an altitude ruler that frame the floating character."""
    s, cr = surface(56, 56)
    cr.set_source_rgba(*INK, 0.9)
    cr.rectangle(0, 0, 56, 3); cr.rectangle(0, 0, 3, 56)
    cr.fill()
    cr.set_source_rgba(*ACC, 1)
    cr.rectangle(0, 0, 14, 7)
    cr.fill()
    b = io.BytesIO()
    s.write_to_png(b)
    b.seek(0)
    c = Image.open(b).convert("RGBA")
    for name, rot in (("tl", 0), ("tr", -90), ("br", 180), ("bl", 90)):
        c.rotate(rot).save(out("corner-%s.png" % name), optimize=True)
    # altitude ruler
    rh = 520
    s, cr = surface(90, rh + 20)
    for i in range(0, rh + 1, 13):
        major = i % 65 == 0
        cr.set_source_rgba(*INK, 0.6 if major else 0.25)
        cr.rectangle(60 - (16 if major else 8), 10 + i, 16 if major else 8, 1.2)
        cr.fill()
        if major:
            text(cr, 36, 14 + i, "%02d" % (40 - i // 13), 9, DIM, anchor="right")
    cr.set_source_rgba(*INK, 0.5)
    cr.rectangle(60, 10, 1.2, rh)
    cr.fill()
    save(s, "ruler.png", 16)
    s, cr = surface(40, 16)
    cr.set_source_rgba(*ACC, 1)
    cr.move_to(0, 8); cr.line_to(14, 0); cr.line_to(14, 16); cr.close_path()
    cr.fill()
    cr.rectangle(14, 7, 26, 2)
    cr.fill()
    save(s, "ruler-mark.png", 8)


def write_cast(roster):
    """Put the roster into futist.script between its @@CAST markers (Plymouth scripts can't include files)."""
    path = os.path.join(OUT, "futist.script")
    s = open(path).read()
    a, b = s.index("// @@CAST"), s.index("// @@END")
    lines = ["// @@CAST (written by make-boot.py): key, name, theme, log ink + dim colours per character",
             "CAST_N = %d;" % len(roster)]
    for i, e in enumerate(roster):
        theme = e.get("theme", "Futist")
        pal = json.load(open(os.path.join(PALETTES, theme + ".json")))["dark"]
        ink, dim = hx(pal["on_surface"]), hx(pal["on_surface_variant"])
        lines.append('cast_key[%d] = "%s"; cast_name[%d] = "%s"; cast_theme[%d] = "%s";'
                     % (i, e["key"], i, e["name"].lower(), i, (theme.split("-", 1)[1] if "-" in theme else theme).lower()))
        lines.append("cast_ink_r[%d] = %.3f; cast_ink_g[%d] = %.3f; cast_ink_b[%d] = %.3f; "
                     "cast_dim_r[%d] = %.3f; cast_dim_g[%d] = %.3f; cast_dim_b[%d] = %.3f;"
                     % (i, ink[0], i, ink[1], i, ink[2], i, dim[0], i, dim[1], i, dim[2]))
    s = s[:a] + "\n".join(lines) + "\n" + s[b:]
    open(path, "w").write(s)


GAUGE_X, GAUGE_Y, SEG_N, SEG_W, SEG_GAP, SEG_H = 110, 890, 36, 28, 7, 46


def gauge():
    w = SEG_N * (SEG_W + SEG_GAP) + 40
    pad = int((SEG_H + 30) * SLANT) + 6
    s, cr = surface(w + pad, SEG_H + 40)
    text(cr, 0, 13, "LINK", 13, INK, bold=True, spacing=3)
    text(cr, 60, 13, "SYNC RATE", 11, DIM, spacing=2)
    for i in range(SEG_N + 1):
        x = i * (SEG_W + SEG_GAP) - 3
        hgt = 8 if i % 6 == 0 else 4
        cr.set_source_rgba(*INK, 0.7 if i % 6 == 0 else 0.35)
        cr.rectangle(x, SEG_H + 26, 1.5, hgt)
        cr.fill()
    cr.set_source_rgba(*INK, 0.5)
    cr.rectangle(0, SEG_H + 26, SEG_N * (SEG_W + SEG_GAP), 1)
    cr.fill()
    save(s, "gauge.png", 16)
    pad = int(SEG_H * SLANT) + 2
    for name, col, a in (("seg-off", INK, 0.10), ("seg-on", ACC, 1.0), ("seg-hot", (1, 1, 1), 1.0),
                         ("seg-warm", WARM, 1.0)):
        s, cr = surface(SEG_W + pad, SEG_H)
        cr.set_source_rgba(*col, a)
        para(cr, 0, 0, SEG_W, SEG_H)
        cr.fill()
        if name == "seg-off":
            cr.set_source_rgba(*INK, 0.25)
            cr.set_line_width(1)
            para(cr, 0.5, 0.5, SEG_W - 1, SEG_H - 1)
            cr.stroke()
        save(s, name + ".png", 16)


def digits():
    for d in "0123456789":
        s, cr = surface(110, 140)
        text(cr, 4, 128, d, 160, INK, family=COND, bold=True, italic=True)
        save(s, "digit-%s.png" % d, 32)
    s, cr = surface(70, 80)
    text(cr, 2, 64, "%", 64, ACC, family=COND, bold=True, italic=True)
    save(s, "digit-pct.png", 32)


def streaks():
    for i, ln in enumerate((260, 520, 900)):
        s, cr = surface(ln, 3)
        g = cairo.LinearGradient(0, 0, ln, 0)
        g.add_color_stop_rgba(0, *INK, 0)
        g.add_color_stop_rgba(0.85, *INK, 0.55)
        g.add_color_stop_rgba(1, 1, 1, 1, 0.95)
        cr.set_source(g)
        cr.rectangle(0, 1, ln, 1.5)
        cr.fill()
        save(s, "streak-%d.png" % i, 32)


def noise_bars():
    for k in range(3):
        s, cr = surface(W, 16)
        x = 0
        while x < W:
            w = rng.randint(6, 120)
            if rng.random() < 0.55:
                col = rng.choice([INK, ACC, CYAN, RED, BG])
                cr.set_source_rgba(*col, rng.uniform(0.25, 0.8))
                cr.rectangle(x, rng.randint(0, 6), w, rng.randint(3, 16))
                cr.fill()
            x += w
        save(s, "noise-%d.png" % k, 32)


def wipe():
    s, cr = surface(560, 22)
    cr.set_source_rgba(*INK, 1)
    para(cr, 0, 0, 560, 22)
    cr.fill()
    save(s, "wipe.png", 4)
    s, cr = surface(16, 22)
    cr.set_source_rgba(*ACC, 1)
    para(cr, 0, 0, 10, 22)
    cr.fill()
    save(s, "tick.png", 4)


def main():
    roster = json.load(open(os.path.join(PORTRAIT, "roster.json")))
    only = set(sys.argv[1:])                 # make-boot.py C D: rebuild just those characters
    clear(only or None)
    for e in roster:
        if only and e["key"] not in only:
            continue
        set_theme(e.get("theme", "Futist"), e["key"])
        background()
        scanlines()
        top_rule()
        bottom_rule()
        headline()
        subbar()
        character(e)
        hud_brackets()
        gauge()
        digits()
        streaks()
        noise_bars()
        wipe()
        print(e["key"], e.get("theme", "Futist"))
    write_cast(roster)
    total = sum(os.path.getsize(os.path.join(OUT, f)) for f in os.listdir(OUT) if f.endswith(".png"))
    print("assets:", len([f for f in os.listdir(OUT) if f.endswith(".png")]), "files,",
          round(total / 1e6, 2), "MB")
    print("head strips", LAYOUT["head_strips"])
    print("character", LAYOUT["char_size"])


if __name__ == "__main__":
    main()
