"""Futist screensaver frame composer: the dithered portrait full screen plus a standby ledger.

No GTK here, so frames can be rendered offline for checking (see test-frame.py).
"""
import math
import os
import sys
import time

import cairo
import numpy as np

PORTRAIT = os.path.expanduser("~/.config/noctalia/futist/portrait")
sys.path.insert(0, PORTRAIT)
import render as R  # noqa: E402

PW, PH = 700, 950           # portrait size on screen (2 px dither cells, like the panel)
R.configure(PW, PH, 2)
DRIFT = 22                  # px the whole layout wanders, against burn-in


def drift(t):
    """Slow Lissajous offset; one full wander takes several minutes."""
    return (DRIFT * math.sin(t / 97.0), DRIFT * 0.8 * math.sin(t / 61.0 + 1.3))


class Composer:
    def __init__(self, sw, sh, clips, mode):
        self.sw, self.sh = sw, sh
        self.r = R.Renderer(clips, mode)
        self.buf = np.empty((PH, PW, 4), np.uint8)
        self.buf[..., 3] = 255

    def set_mode(self, mode):
        self.r.set_mode(mode)

    def frame(self, st, surf):
        """Draw one frame into surf (screen-sized cairo surface)."""
        p = self.r.pal
        face, ink, ink2, acc, linec = p["face"], p["ink"], p["ink2"], p["accent"], p["line"]
        sw, sh = self.sw, self.sh
        dx, dy = drift(st["t"])
        cr = cairo.Context(surf)
        cr.set_source_rgb(*face[:3])
        cr.paint()

        # ---- portrait, framed like the wallpaper's FIG panels
        img = self.r.render(st)
        b = self.buf
        b[..., 0], b[..., 1], b[..., 2] = img[..., 2], img[..., 1], img[..., 0]
        psurf = cairo.ImageSurface.create_for_data(memoryview(b), cairo.FORMAT_RGB24, PW, PH, PW * 4)
        px = round(sw * 0.085 + dx)
        py = round((sh - PH) / 2 + dy)
        cr.set_source_surface(psurf, px, py)
        cr.paint()
        cr.set_source_rgba(*linec[:3], 1)
        cr.set_line_width(1)
        cr.rectangle(px - 10.5, py - 10.5, PW + 21, PH + 21)
        cr.stroke()
        for cx, cy, sx, sy in ((px - 10, py - 10, 1, 1), (px + PW + 10, py - 10, -1, 1),
                               (px - 10, py + PH + 10, 1, -1), (px + PW + 10, py + PH + 10, -1, -1)):
            R.line(cr, cx, cy, cx + 22 * sx, cy, ink2, 1.6)
            R.line(cr, cx, cy, cx, cy + 22 * sy, ink2, 1.6)
        R.box(cr, px, py - 10 - 30, 250, 22, face)
        R.text(cr, px, py - 22, "FIG. %02d // %s" % (st.get("fig", 1), st["subject"].upper()), 11, ink2, bold=True, spacing=1.3)
        R.text(cr, px + PW, py - 22, "F %03d / %03d" % (st["frame"], st["frames"]), 11, ink2,
               anchor="right", spacing=0.9)

        # ---- standby ledger, right of the portrait
        x = px + PW + 110
        right = sw - 70 + dx
        y = py + 40
        R.text(cr, x, y, "FUTIST // STANDBY", 13, ink2, bold=True, spacing=2.4)
        R.line(cr, x, y + 16, right, y + 16, linec, 1)

        now = st["now"]
        hhmm = time.strftime("%H:%M", now)
        w = R.text(cr, x - 8, y + 250, hhmm, 230, ink, font=R.SANS_COND, bold=True, italic=True, spacing=-6)
        R.text(cr, x + w + 6, y + 250, time.strftime(":%S", now), 54, ink2, bold=True)
        date = time.strftime("%A %d.%m.%y", now).upper() + " · W%02d" % int(time.strftime("%V", now))
        R.text(cr, x, y + 310, date, 22, ink2, spacing=2.0)

        R.line(cr, x, y + 352, right, y + 352, linec, 1)
        e = st.get("energy", 0.0)
        meter = "".join("#" if i < round(e * 16) else "." for i in range(16))
        idle = int(st["idle_s"])
        rows = [
            ("IDLE", "%02d:%02d:%02d" % (idle // 3600, idle // 60 % 60, idle % 60)),
            ("SIGNAL", meter + ("  QUIET" if st.get("quiet") else "")),
            ("RATE", "%.2fX   LOOP %02d" % (st.get("rate", 1.0), st.get("loops", 0))),
        ]
        track = st.get("track")
        if track:
            rows.append(("PLAYING", track))
        for k, (a, v) in enumerate(rows):
            yy = y + 392 + k * 34
            R.text(cr, x, yy, a, 13, ink2, bold=True, spacing=1.6)
            vv = v if len(v) <= 46 else v[:45] + "…"
            R.text(cr, x + 150, yy, vv, 17, ink if a in ("PLAYING", "SIGNAL") else ink2, spacing=0.6)

        # beat bar under the ledger
        pulse = st.get("pulse", 0.0)
        bar_y = y + 392 + len(rows) * 34 + 6
        R.box(cr, x, bar_y, (right - x) * min(1.0, 0.04 + pulse), 3, acc)

        # spectrum: 16 columns of square cells filling the space under the ledger
        bars = st.get("bars") or [0.0] * 16
        top, bottom = bar_y + 50, py + PH - 46
        cols, gap = len(bars), 6
        cw = (right - 60 - x - gap * (cols - 1)) / cols
        cell = 12
        rows_n = max(4, int((bottom - top) // (cell + 5)))
        for i, v in enumerate(bars):
            cx = x + i * (cw + gap)
            lit = v * rows_n
            for r in range(rows_n):
                cy = bottom - (r + 1) * (cell + 5) + 5
                on = max(0.0, min(1.0, lit - r))
                if on > 0:
                    colr = acc if r + 1 >= lit - 1 else ink2
                    R.box(cr, cx, cy, cw, cell, colr, alpha=0.35 + 0.65 * on)
                else:
                    R.box(cr, cx, cy, cw, cell, linec, alpha=0.35)
        R.text(cr, x, top - 14, "SPECTRUM  ·  16 BANDS  ·  PIPEWIRE", 11, ink2, spacing=1.6, alpha=0.8)

        R.text(cr, x, py + PH - 4, "PRESS ANY KEY  ·  MOVE THE MOUSE TO RETURN", 12, ink2, spacing=1.8, alpha=0.8)

        # accent side tab, bottom-right, like the panel
        tx, ty = right - 34 + 34, py + PH - 260
        R.box(cr, tx, ty, 34, 260, acc)
        cr.save()
        cr.translate(tx + 23, ty + 244)
        cr.rotate(-math.pi / 2)
        R.text(cr, 0, 0, "FUTIST // " + R.HOST_LABEL, 14, p["on_accent"], font=R.MONO, bold=True, spacing=1.8)
        cr.restore()

        # fade in from black
        fade = st.get("fade", 1.0)
        if fade < 1.0:
            cr.set_source_rgba(0, 0, 0, 1.0 - fade)
            cr.paint()
        surf.flush()
