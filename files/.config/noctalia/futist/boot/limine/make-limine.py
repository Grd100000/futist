#!/usr/bin/env python3
"""Futist look for the Limine boot menu: a 1920x1080 wallpaper plus the matching global options.

    make-limine.py [THEME]     THEME defaults to the live theme (Futist-Sakura etc.)

Writes, next to this file:
    futist-limine.png    the wallpaper (top/bottom rules and grid shared with the Plymouth splash)
    futist-limine.conf   Limine global options (colours, margin, branding) for that theme
Install both with `sudo ./install.sh` (copies the PNG to the ESP and puts the options at the top of
/boot/limine.conf, between `# >>> futist` markers; everything else in that file is kept).

Limine centres the menu in its terminal, which is the screen minus `term_margin` on every side; the
panel drawn here is centred to match. Menu text, colours and the selection bar come from the options,
not the picture.
"""
import importlib.util
import io
import json
import os
import shutil
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
import futistconf  # noqa: E402

import cairo
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
BOOT = os.path.dirname(HERE)

# borrow the splash's drawing code and layers (rules, grid, fonts); they render into a scratch folder
TMP = tempfile.mkdtemp(prefix="futist-limine-")
os.environ["FUTIST_BOOT_OUT"] = TMP
spec = importlib.util.spec_from_file_location("make_boot", os.path.join(BOOT, "make-boot.py"))
mb = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mb)

W, H = mb.W, mb.H
MARGIN = 120                     # term_margin: keeps Limine's text clear of the top and bottom rules
PANEL_W, PANEL_H = 860, 440      # frame behind the menu (centred, as the menu is)
PX, PY = (W - PANEL_W) // 2, (H - PANEL_H) // 2 + 10


def hexs(c):
    return "%02x%02x%02x" % tuple(round(v * 255) for v in c)


def layer(name):
    return Image.open(os.path.join(TMP, name)).convert("RGBA")


def cairo_to_pil(s):
    b = io.BytesIO()
    s.write_to_png(b)
    b.seek(0)
    return Image.open(b).convert("RGBA")


def panel():
    """Frame, header tab, side scales and footer around the centred menu."""
    s, cr = mb.surface(W, H)
    BG, ACC, INK, DIM, WARM, TER = mb.BG, mb.ACC, mb.INK, mb.DIM, mb.WARM, mb.TER
    # darkened well, so the menu reads over the grid
    cr.set_source_rgba(*BG, 0.78)
    cr.rectangle(PX, PY, PANEL_W, PANEL_H)
    cr.fill()
    cr.set_source_rgba(*ACC, 0.05)
    cr.set_line_width(1)
    cr.save()
    cr.rectangle(PX, PY, PANEL_W, PANEL_H)
    cr.clip()
    for x in range(PX - 200, PX + PANEL_W + 200, 14):         # faint slanted hatching, as on the splash
        cr.move_to(x, PY + PANEL_H)
        cr.line_to(x + PANEL_H * mb.SLANT, PY)
    cr.stroke()
    cr.restore()
    # thin border + accent corner brackets
    cr.set_source_rgba(*INK, 0.22)
    cr.rectangle(PX + 0.5, PY + 0.5, PANEL_W - 1, PANEL_H - 1)
    cr.stroke()
    cr.set_source_rgba(*ACC, 1)
    L, T = 34, 3
    for cx, cy, dx, dy in ((PX, PY, 1, 1), (PX + PANEL_W, PY, -1, 1), (PX, PY + PANEL_H, 1, -1),
                           (PX + PANEL_W, PY + PANEL_H, -1, -1)):
        cr.rectangle(cx, cy, dx * L, dy * T)
        cr.rectangle(cx, cy, dx * T, dy * L)
    cr.fill()
    # header tab: slanted accent block with the title knocked out
    th = 34
    cr.set_source_rgba(*ACC, 1)
    mb.para(cr, PX, PY - th - 10, 330, th)
    cr.fill()
    mb.text(cr, PX + 26, PY - 20, "SELECT  //  BOOT TARGET", 17, BG, family=mb.COND, bold=True, italic=True,
            spacing=2.5)
    cr.set_source_rgba(*WARM, 1)
    mb.para(cr, PX + 346, PY - th - 10, 26, th)
    cr.fill()
    mb.text(cr, PX + PANEL_W, PY - 22, "LIMINE  .  UEFI", 11, DIM, spacing=2.2, anchor="right")
    # side scales, like the splash's gauge ruler
    for sx, side in ((PX - 46, -1), (PX + PANEL_W + 46, 1)):
        cr.set_source_rgba(*INK, 0.5)
        cr.rectangle(sx, PY, 1.5, PANEL_H)
        cr.fill()
        for i, y in enumerate(range(PY, PY + PANEL_H + 1, 22)):
            major = i % 5 == 0
            ln = 12 if major else 6
            cr.rectangle(sx if side > 0 else sx - ln + 1.5, y, ln, 1.2)
            if major:
                mb.text(cr, sx + side * 18, y + 4, "%02d" % (20 - i), 9, DIM, alpha=0.8,
                        anchor="left" if side > 0 else "right")
        cr.fill()
    cr.set_source_rgba(*ACC, 1)                                  # marker between left scale and panel
    my = PY + PANEL_H // 2
    cr.move_to(PX - 26, my); cr.line_to(PX - 38, my - 7); cr.line_to(PX - 38, my + 7); cr.close_path()
    cr.fill()
    # footer bar under the panel
    fy = PY + PANEL_H + 16
    cr.set_source_rgba(*INK, 0.55)
    cr.set_line_width(1.2)
    mb.para(cr, PX + 1, fy, PANEL_W - 60, 30)
    cr.stroke()
    cr.set_source_rgba(*WARM, 1)
    mb.para(cr, PX + 1, fy, 30, 30)
    cr.fill()
    mb.text(cr, PX + 48, fy + 21, "PILOT LINK  //  AWAITING INPUT", 14, INK, family=mb.COND, bold=True,
            italic=True, spacing=2.4)
    mb.text(cr, PX + PANEL_W - 84, fy + 21, ">>>", 14, ACC, family=mb.COND, bold=True, italic=True,
            anchor="right")
    # small FUTIST mark at the left, under the top rule
    cr.set_source_rgba(*ACC, 1)
    mb.para(cr, 110, 150, 250, 64)
    cr.fill()
    cr.set_operator(cairo.OPERATOR_CLEAR)
    mb.font(cr, mb.COND, 70, bold=True, italic=True)
    cr.move_to(136, 150 + 56)
    cr.show_text("FUTIST")
    cr.set_operator(cairo.OPERATOR_OVER)
    mb.text(cr, 110, 240, "STAGE 0  //  BOOT LOADER", 11, DIM, spacing=2.2)
    return cairo_to_pil(s)


def options(name):
    pal = json.load(open(os.path.join(mb.PALETTES, name + ".json")))["dark"]
    t = pal["terminal"]
    n, b = t["normal"], t["bright"]
    order = ("black", "red", "green", "yellow", "blue", "magenta", "cyan", "white")
    lines = [
        "# Futist look (%s), from ~/.config/noctalia/futist/boot/limine/make-limine.py" % name,
        "wallpaper: boot():/futist-limine.png",
        "wallpaper_style: stretched",
        "interface_resolution: 1920x1080",
        "interface_branding: %s  .  %s  .  STAGE 0" % (futistconf.label("identity.host"), futistconf.detect_distro()),
        "interface_branding_colour: " + hexs(mb.ACC),
        "interface_help_colour: " + hexs(mb.DIM),
        "interface_help_colour_bright: " + hexs(mb.ACC),
        "term_margin: %d" % MARGIN,
        "term_margin_gradient: 0",
        "term_background: ff" + hexs(mb.BG),          # fully see-through: the panel is in the wallpaper
        "term_foreground: " + hexs(mb.INK),
        "term_background_bright: " + hexs(mb.BG),
        "term_foreground_bright: " + hexs(mb.INK),
        "term_palette: " + ";".join(n[k].lstrip("#") for k in order),
        "term_palette_bright: " + ";".join(b[k].lstrip("#") for k in order),
    ]
    return "\n".join(lines) + "\n"


def main():
    name = sys.argv[1] if len(sys.argv) > 1 else json.load(
        open(os.path.expanduser("~/.local/state/futist/palette.json")))["scheme"]
    mb.set_theme(name, "x")
    mb.SUFFIX = ""
    mb.background(); mb.scanlines(); mb.top_rule(); mb.bottom_rule()
    im = layer("bg.png")
    im.alpha_composite(panel())
    im.alpha_composite(layer("rule-top.png"), (0, 10))
    im.alpha_composite(layer("rule-bottom.png"), (0, mb.LAYOUT["rule_bottom_y"]))
    im.alpha_composite(layer("scan.png"))
    im.convert("RGB").save(os.path.join(HERE, "futist-limine.png"), optimize=True)
    open(os.path.join(HERE, "futist-limine.conf"), "w").write(options(name))
    shutil.rmtree(TMP, ignore_errors=True)
    print("theme", name, "->", os.path.join(HERE, "futist-limine.png"))


if __name__ == "__main__":
    main()
