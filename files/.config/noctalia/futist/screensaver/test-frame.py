#!/usr/bin/env python3
"""Render one screensaver frame per mode to PNGs, without touching the screen."""
import locale, os, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
locale.setlocale(locale.LC_TIME, "")
import cairo
import saver_render as S
out = sys.argv[1] if len(sys.argv) > 1 else "/tmp"
t = time.monotonic()
clips = [S.R.Clip("C", os.path.join(S.PORTRAIT, "C.mp4")), S.R.Clip("D", os.path.join(S.PORTRAIT, "D.mp4"))]
print("clips loaded in %.1fs, %d MB" % (time.monotonic() - t, sum(c.lum.nbytes + c.accent.nbytes for c in clips) // 2**20))
for mode in ("dark", "light"):
    comp = S.Composer(1920, 1080, clips, mode)
    surf = cairo.ImageSurface(cairo.FORMAT_RGB24, 1920, 1080)
    st = {"clip": clips[0], "pos": 40.0, "t": 0.0, "now": time.localtime(), "subject": "C", "frame": 40,
          "frames": clips[0].loop_len, "energy": 0.45, "rate": 1.1, "loops": 3, "idle_s": 754,
          "track": "Artist Name — A Fairly Long Track Title", "pulse": 0.3, "bars": [0.9, 0.8, 0.7, 0.75, 0.6, 0.55, 0.5, 0.42, 0.38, 0.33, 0.3, 0.25, 0.22, 0.18, 0.12, 0.08], "glitch": 0.0, "flash": 0.0, "rgbsplit": 0.1}
    comp.frame(st, surf)
    t = time.monotonic()
    for _ in range(20):
        comp.frame(st, surf)
    print(mode, "frame cost %.1f ms" % ((time.monotonic() - t) / 20 * 1000))
    surf.write_to_png(os.path.join(out, "saver_%s.png" % mode))
