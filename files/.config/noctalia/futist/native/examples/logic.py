#!/usr/bin/env python3
"""Window-cover and beat logic: Rust against the code of the Python version.  python3 logic.py LOGIC_BINARY"""
import io, json, os, random, re, subprocess, sys, types
src = open(os.path.expanduser("~/.config/noctalia/futist/portrait/futist-portrait.py")).read()
cut = lambda a, b: src[src.index(a):src.index(b, src.index(a))]
clock = [0.0]
ns = dict(MONITOR=None, X=40, Y=128, W=560, H=760, BARS=16, time=types.SimpleNamespace(monotonic=lambda: clock[0]))
exec(cut("def panel_covered", "class HyprEvents"), ns)
body = cut("    def _read(self, f):", "# ----"); exec(re.sub(r"^    ", "", body, flags=re.M), ns)
r = random.Random(5); covers, want = [], []
live = [json.loads(subprocess.run(["hyprctl", "-j", k], capture_output=True).stdout or "[]") for k in ("monitors", "clients")]
for n in range(4000):
    if n == 0 and live[0]: m, c = live
    else:
        m = [dict(name="A", x=r.choice([0, 1920]), y=r.choice([0, 100]), activeWorkspace=dict(id=r.randint(1, 3)), specialWorkspace=dict(id=r.choice([0, -98])))]
        c = [dict(mapped=r.random() < .9, hidden=r.random() < .1, workspace=dict(id=r.choice([1, 2, 3, -98])), at=[r.randint(-100, 2700), r.randint(-100, 1000)],
                  size=[r.choice([1, 40, 300, 1900]), r.choice([1, 28, 128, 900])]) for _ in range(r.randint(0, 3))]
        if r.random() < .3 and c: c[0].update(at=[m[0]["x"] + r.choice([599, 600, 601, 0]), m[0]["y"] + r.choice([887, 888, 0])], size=[r.choice([40, 41]), r.choice([128, 129])])
    covers.append([m, c]); ns["hypr_json"] = lambda k: m if k == "monitors" else c; want.append(str(ns["panel_covered"]()).lower())
a = types.SimpleNamespace(energy=0., bass=0., beat_at=0., beat_amp=0.); bars = []
class F:
    n = 0
    def read(s, k):
        if s.n: want.append("%.9f %.9f %.9f" % (a.energy, a.beat_at, a.beat_amp))
        s.n += 1; clock[0] = 1 + s.n / 40
        if s.n > 4000: return b""
        kick = 200 if s.n % 19 < 2 else 0
        b = bytes(min(255, r.randint(0, 70) + (kick if i < 3 else 0)) for i in range(16)); bars.append([clock[0], list(b)]); return b
ns["_read"](a, F())
got = subprocess.run([sys.argv[1]], input=json.dumps(dict(covers=covers, bars=bars)), capture_output=True, text=True, check=True).stdout.split("\n")[:-1]
bad = [i for i, (x, y) in enumerate(zip(got, want)) if x != y]
print("logic: %d cover cases (%d covered), %d readings, %d beats; %d differ" % (len(covers), want[:4000].count("true"), len(bars), len({w.split()[1] for w in want[4000:]}) - 1, len(bad)))
sys.exit(bool(bad) or len(got) != len(want))
