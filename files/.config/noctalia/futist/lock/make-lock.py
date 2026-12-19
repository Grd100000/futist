#!/usr/bin/env python3
"""Futist lock screen backgrounds (lock-dark.png, lock-light.png).

Same layout as the screensaver: the dithered portrait still on the left, a ledger
frame on the right. Noctalia's own lock widgets (clock, date, password box) sit in
the empty right column; see the [lockscreen_widgets] block in the Noctalia state file.
Re-run after changing the palette: python3 make-lock.py
"""
import math
import os
import sys

import cairo

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.expanduser("~/.config/noctalia/futist/screensaver"))
import saver_render as S  # noqa: E402  (configures the portrait renderer to 700x950)
sys.path.insert(0, os.path.dirname(HERE))
import futistconf  # noqa: E402
CONF = futistconf.load()
WHO = "%s @ %s" % ((CONF["identity"]["name"] or os.environ.get("USER", "")).upper(), futistconf.label("identity.host", CONF))

R = S.R
SW, SH = 1920, 1080
PX, PY = round(SW * 0.085), round((SH - S.PH) / 2)   # same spot as the screensaver
RIGHT = SW - 70


def make(mode, clip, pos, kind="lock", out=None):
    boot = kind == "boot"
    login = kind == "login"          # the Futist login screen (greeter/): USER and SESSION values are drawn live
    r = R.Renderer([clip], mode)
    p = r.pal
    face, ink, ink2, acc, linec = p["face"], p["ink"], p["ink2"], p["accent"], p["line"]
    surf = cairo.ImageSurface(cairo.FORMAT_RGB24, SW, SH)
    cr = cairo.Context(surf)
    cr.set_source_rgb(*face[:3])
    cr.paint()

    img = r.render({"clip": clip, "pos": pos})
    buf = bytearray(S.PH * S.PW * 4)
    import numpy as np
    b = np.frombuffer(buf, np.uint8).reshape(S.PH, S.PW, 4)
    b[..., 0], b[..., 1], b[..., 2], b[..., 3] = img[..., 2], img[..., 1], img[..., 0], 255
    ps = cairo.ImageSurface.create_for_data(buf, cairo.FORMAT_RGB24, S.PW, S.PH, S.PW * 4)
    cr.set_source_surface(ps, PX, PY)
    cr.paint()
    cr.set_source_rgba(*linec[:3], 1)
    cr.set_line_width(1)
    cr.rectangle(PX - 10.5, PY - 10.5, S.PW + 21, S.PH + 21)
    cr.stroke()
    for cx, cy, sx, sy in ((PX - 10, PY - 10, 1, 1), (PX + S.PW + 10, PY - 10, -1, 1),
                           (PX - 10, PY + S.PH + 10, 1, -1), (PX + S.PW + 10, PY + S.PH + 10, -1, -1)):
        R.line(cr, cx, cy, cx + 22 * sx, cy, ink2, 1.6)
        R.line(cr, cx, cy, cx, cy + 22 * sy, ink2, 1.6)
    R.text(cr, PX, PY - 22, "FIG. 01 // " + clip.title.upper(), 11, ink2, bold=True, spacing=1.3)
    R.text(cr, PX + S.PW, PY - 22, "STANDBY" if boot or login else "HOLD", 11, ink2, anchor="right", spacing=1.3)

    x = PX + S.PW + 110
    y = PY + 40
    R.text(cr, x, y, "FUTIST // BOOT" if boot else "FUTIST // LOGIN" if login else "FUTIST // LOCKED", 13, ink2,
           bold=True, spacing=2.4)
    box_w = 12
    R.box(cr, RIGHT - box_w, y - 11, box_w, box_w, acc)       # status light
    R.line(cr, x, y + 16, RIGHT, y + 16, linec, 1)
    # the clock and date widgets go between these rules (boot: the big wordmark)
    if boot:
        R.text(cr, x - 6, y + 250, "FUTIST", 196, ink, font=R.MONO, bold=True, spacing=-4)
        R.text(cr, x, y + 312, "CACHYOS  ·  HYPRLAND  ·  NOCTALIA", 17, acc, bold=True, spacing=0.8)
    R.line(cr, x, y + 352, RIGHT, y + 352, linec, 1)
    if login:
        R.text(cr, x, y + 392, "USER", 13, ink2, bold=True, spacing=1.6)
        R.text(cr, x, y + 426, "SESSION", 13, ink2, bold=True, spacing=1.6)
        R.box(cr, x, y + 446, (RIGHT - x) * 0.22, 3, acc)
    else:
        R.text(cr, x, y + 392, "SESSION", 13, ink2, bold=True, spacing=1.6)
        R.text(cr, x + 150, y + 392, WHO + "  //  HYPRLAND", 17, ink2, spacing=0.6)
        R.text(cr, x, y + 426, "STATUS", 13, ink2, bold=True, spacing=1.6)
    if login:
        pass
    elif boot:
        R.text(cr, x + 150, y + 426, "STARTING", 17, ink, spacing=0.6)
        # the boot splash draws its progress cells and messages below this
    else:
        R.text(cr, x + 150, y + 426, "LOCKED  //  ENTER PASSWORD TO RESUME", 17, ink, spacing=0.6)
        R.box(cr, x, y + 446, (RIGHT - x) * 0.22, 3, acc)
    # the password box widget sits below this
    R.text(cr, x, PY + S.PH - 4, "POWER ON  ·  SELF TEST  ·  MOUNT  ·  SESSION" if boot
           else "AUTH  ·  GREETD  ·  SESSION" if login else "AUTH  ·  PAM  ·  FINGERPRINT",
           12, ink2, spacing=1.8, alpha=0.8)

    tx, ty = RIGHT, PY + S.PH - 260
    R.box(cr, tx, ty, 34, 260, acc)
    cr.save()
    cr.translate(tx + 23, ty + 244)
    cr.rotate(-math.pi / 2)
    R.text(cr, 0, 0, "FUTIST // " + futistconf.label("identity.host", CONF), 14, p["on_accent"], font=R.MONO, bold=True, spacing=1.8)
    cr.restore()
    surf.flush()
    out = out or os.path.join(HERE, "lock-%s.png" % mode)
    surf.write_to_png(out)
    return out


if __name__ == "__main__":
    roster = R.load_roster()
    clip = R.Clip(roster[0]["key"], roster[0]["path"], roster[0]["name"]) if roster else R.BlankClip()
    if len(sys.argv) > 2 and sys.argv[1] == "--login":       # make-lock.py --login OUTDIR  (greeter assets)
        for m in ("dark", "light"):
            print(make(m, clip, 6.0, kind="login", out=os.path.join(sys.argv[2], "login-%s.png" % m)))
        sys.exit(0)
    for m in ("dark", "light"):
        print(make(m, clip, 6.0))
    # kind="boot" draws the earlier ledger-style boot background (replaced by ../boot/make-boot.py)
