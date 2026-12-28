#!/usr/bin/env python3
"""Compare the Rust drawing with the Python original, frame by frame, without a window.
  python3 check.py panel|saver CHECK_BINARY WORK_DIR [CLIP KEYS]"""
import json, locale, os, random, subprocess, sys, time
kind, binary, work = sys.argv[1:4]
keys = sys.argv[4] if len(sys.argv) > 4 else "CF"
FUT = os.path.expanduser("~/.config/noctalia/futist")
sys.path[:0] = [FUT + "/portrait", FUT + "/screensaver"]
import numpy as np, cairo
if kind == "saver":
    import saver_render as S; R = S.R
else:
    import render as R
locale.setlocale(locale.LC_TIME, "")

class Rec:
    """random.Random that writes down every value it hands out"""
    def __init__(s, seed): s.r, s.log = random.Random(seed), []
    def __getattr__(s, name):
        f = getattr(s.r, name)
        def g(*a):
            v = f(*a); s.log.append(v); return v
        return g

clips = {k: R.Clip(k, "%s/portrait/%s.mp4" % (FUT, k), "Mira Hoshino") for k in keys}
os.makedirs(work, exist_ok=True)
base = dict(glitch=0., flash=0., rgbsplit=0., pulse=0., energy=0.05, rate=0.7, idle=True, fade=1., t=0., track=None)
looks = [dict(pos=40.3), dict(pos=2.6, energy=.45, rate=1.12, idle=False), dict(pos=114.8, rgbsplit=.4, pulse=.3),
         dict(pos=60., glitch=.2, rgbsplit=.3, pulse=.31, t=200., track="Artist Name — A Fairly Long Track Title That Runs On"),
         dict(pos=77.7, glitch=.9, flash=.8, rgbsplit=1., pulse=.93, energy=.8, idle=False, t=431.),
         dict(pos=30.1, trans=.009, fade=.4), dict(pos=30.1, trans=.35, pulse=.5), dict(pos=99.9, trans=.8, t=77.)]
cases, want = [], []
for a, k in enumerate(keys):
    for mode in ("dark", "light"):
        r = R.Renderer([], mode)
        noise = os.path.join(work, "noise-%s" % kind)
        r.noise.astype("<f4").tofile(noise)
        for j, look in enumerate(looks):
            st = dict(base, **look)
            sizes = [(R.W, R.H)] if kind == "panel" else [(1920, 1080)] + ([(1366, 768)] if j == 0 else [])
            for w, h in sizes:
                r.rnd = Rec(j)
                other = keys[(a + 1) % len(keys)] if "trans" in look else None
                bars = [round(.95 * .9 ** i, 3) for i in range(16)]
                ep = 1798500000 + j
                f = dict(st, clip=clips[k], next_clip=clips[other] if other else None, next_pos=5.5, trans=st.get("trans", 0.), subject="Mira Hoshino",
                         source=clips[k].source, fig=3, frame=int(st["pos"]), frames=clips[k].loop_len, loops=3, quiet=st["idle"], bars=bars, idle_s=4754, now=time.localtime(ep))
                if kind == "panel":
                    img = R.compose(r, f)[1].copy()
                else:
                    c = S.Composer(w, h, [], mode); c.r = r
                    s = cairo.ImageSurface(cairo.FORMAT_RGB24, w, h); c.frame(f, s)
                    img = np.frombuffer(s.get_data(), np.uint8).reshape(h, w, 4).copy()
                out = os.path.join(work, "%s-%s-%s-%d-%d.raw" % (kind, k, mode, j, w))
                cases.append(dict(st, kind=kind, mode=mode, w=w, h=h, clip="%s/portrait/%s.mp4" % (FUT, k), next="%s/portrait/%s.mp4" % (FUT, other) if other else None,
                                  next_pos=5.5, title="Mira Hoshino", noise=noise, replay=r.rnd.log, bars=bars, epoch=ep, out=out))
                want.append(img)
spec = os.path.join(work, kind + ".json")
json.dump(cases, open(spec, "w"))
p = subprocess.run([binary, spec], capture_output=True, text=True)
if p.returncode: sys.exit(p.stderr)
ms = [float(l.split()[-1]) for l in p.stdout.splitlines()]
bad = 0
for c, a in zip(cases, want):
    b = np.fromfile(c["out"], np.uint8).reshape(a.shape)
    d = np.abs(a[..., :3].astype(int) - b[..., :3]).max(-1)
    n = int((d > 0).sum())
    if n > d.size // 10000:
        bad += 1
    if n: print(os.path.basename(c["out"]), "different pixels:", n, "of", d.size, "largest", d.max(), "box", [int(v) for v in (*np.argwhere(d)[0], *np.argwhere(d).max(0))])
print("%s: %d frames, %d over 0.01 %%; Rust draws one in %.1f ms (median)" % (kind, len(cases), bad, sorted(ms)[len(ms) // 2]))
sys.exit(bad > 0)
