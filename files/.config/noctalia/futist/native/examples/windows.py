#!/usr/bin/env python3
"""End-to-end test of the windows against a stand-in Wayland compositor (nothing appears on screen):
input that must and must not close the screensaver, monitor unplugged and back, buffers never given back.
  python3 windows.py BINARY WORK_DIR"""
import array, mmap, os, shutil, signal, socket, struct, subprocess, sys, threading, time
BIN, WORK = os.path.abspath(sys.argv[1]), sys.argv[2]
RT = os.environ.get("XDG_RUNTIME_DIR", "")

class Fake(threading.Thread):
    def __init__(s, name, args, env=None, pid=None):
        super().__init__(daemon=True)
        s.dir = os.path.join(WORK, name); shutil.rmtree(s.dir, ignore_errors=True); os.makedirs(s.dir, 0o700)
        for f in ("pipewire-0", "pulse"):
            if RT: os.symlink(os.path.join(RT, f), os.path.join(s.dir, f))
        if pid: open(s.dir + "/futist-screensaver.pid", "w").write(str(pid))
        s.srv = socket.socket(socket.AF_UNIX); s.srv.bind(s.dir + "/wl"); s.srv.listen()
        s.lock, s.fds, s.obj, s.pools, s.bufs = threading.RLock(), [], {1: "wl_display"}, {}, {}
        s.frames, s.release, s.layer, s.info, s.reg, s.att, s.last, s.shown, s.opened = 0, True, None, {}, None, None, None, None, 0
        s.out_name, s.hold = 50, []
        e = dict(os.environ, XDG_RUNTIME_DIR=s.dir, WAYLAND_DISPLAY="wl", **(env or {})); e.pop("HYPRLAND_INSTANCE_SIGNATURE", None); e.pop("WAYLAND_SOCKET", None)
        s.log = open(s.dir + "/log", "w+")
        s.p = subprocess.Popen([BIN] + args, env=e, stdout=s.log, stderr=s.log)
        s.c, _ = s.srv.accept(); s.start()
    def ev(s, o, op, fmt="", *a):
        b = b""
        for f, v in zip(fmt, a):
            if f == "s": v = v.encode() + b"\0"; b += struct.pack("I", len(v)) + v + b"\0" * (-len(v) % 4)
            else: b += struct.pack({"u": "I", "i": "i", "f": "i"}[f], int(v * 256) if f == "f" else v)
        with s.lock:
            try: s.c.sendall(struct.pack("II", o, (len(b) + 8) << 16 | op) + b)
            except OSError: pass
    def find(s, kind): return next((i for i, k in s.obj.items() if k == kind), None)
    def gone(s, o): s.obj.pop(o, None); s.ev(1, 1, "u", o)
    def run(s):
        buf = b""
        while True:
            try: d, anc, _, _ = s.c.recvmsg(65536, socket.CMSG_SPACE(64))
            except OSError: return
            if not d: return
            for _, _, x in anc: s.fds += array.array("i", x[:len(x) // 4 * 4])
            buf += d
            while len(buf) >= 8:
                o, n = struct.unpack_from("II", buf)
                if len(buf) < n >> 16: break
                s.req(o, n & 0xffff, buf[8:n >> 16]); buf = buf[n >> 16:]
    def req(s, o, op, b):
        k = s.obj.get(o); u = struct.unpack("%dI" % (len(b) // 4), b); i = struct.unpack("%di" % (len(b) // 4), b)
        if k == "wl_display" and op == 0: s.ev(u[0], 0, "u", 1); s.ev(1, 1, "u", u[0])
        elif k == "wl_display":
            s.reg = u[0]; s.obj[u[0]] = "wl_registry"
            for n, (g, v) in enumerate((("wl_compositor", 6), ("wl_shm", 1), ("zwlr_layer_shell_v1", 4), ("wl_seat", 7)), 1): s.ev(s.reg, 0, "usu", n, g, v)
            s.ev(s.reg, 0, "usu", s.out_name, "wl_output", 4)
        elif k == "wl_registry":
            l = u[1]; kind = b[8:8 + l - 1].decode(); new = u[-1]; s.obj[new] = kind
            if kind == "wl_seat": s.ev(new, 0, "u", 3)
            if kind == "wl_output": s.ev(new, 4, "s", "FAKE-1"); s.ev(new, 2)
        elif k == "wl_compositor": s.obj[u[0]] = ("wl_surface", "wl_region")[op]
        elif k == "wl_shm":
            fd = s.fds.pop(0); s.obj[u[0]] = "wl_shm_pool"; s.pools[u[0]] = mmap.mmap(fd, u[1], prot=mmap.PROT_READ); os.close(fd)
        elif k == "wl_shm_pool" and op == 0: s.obj[u[0]] = "wl_buffer"; s.bufs[u[0]] = (s.pools[o],) + u[1:5]
        elif k == "wl_surface" and op == 1: s.att = u[0]
        elif k == "wl_surface" and op == 5: s.info["input"] = (u[0], s.obj.get(u[0]))
        elif k == "wl_region" and op == 1: s.info["region_filled"] = True
        elif k == "wl_surface" and op == 6:
            if s.att:
                m, off, w, h, st = s.bufs[s.att]; s.shown = (m[off:off + st * h], w, h); s.frames += 1
                if s.last and s.release: s.ev(s.last, 0)
                elif s.last: s.hold.append(s.last)
                s.last, s.att = s.att, None
            elif s.layer and not s.info.get("conf"): s.info["conf"] = 1; s.ev(s.layer, 0, "uuu", 7, *s.info["size"] if s.info["size"][0] else (1920, 1080))
        elif k == "zwlr_layer_shell_v1" and op == 0:
            s.layer = u[0]; s.obj[u[0]] = "layer"; s.opened += 1; s.info = {"conf": 0, "level": u[3], "ns": b[20:20 + u[4] - 1].decode(), "input": s.info.get("input")}
        elif k == "layer" and op < 5: s.info[("size", "anchor", "zone", "margin", "kbd")[op]] = i if op != 1 else u
        elif k == "wl_seat" and op < 2: s.obj[u[0]] = ("wl_pointer", "wl_keyboard")[op]
        if (k, op) in {("wl_surface", 0), ("wl_region", 0), ("wl_buffer", 0), ("wl_shm_pool", 1), ("layer", 7), ("wl_output", 0)}:
            if o == s.last: s.last = None
            if o == s.layer: s.layer = None
            s.gone(o)
    # what a user does
    def key(s): s.ev(s.find("wl_keyboard"), 3, "uuuu", 1, 1, 30, 1)
    def click(s): s.ev(s.find("wl_pointer"), 3, "uuuu", 1, 1, 272, 1)
    def scroll(s): s.ev(s.find("wl_pointer"), 4, "uuf", 1, 0, 10)
    def enter(s, x, y): s.ev(s.find("wl_pointer"), 0, "uuff", 1, s.find("wl_surface"), x, y)
    def move(s, x, y): s.ev(s.find("wl_pointer"), 2, "uff", 1, x, y)
    def unplug(s): s.ev(s.reg, 1, "u", s.out_name); s.ev(s.layer, 1)
    def plug(s): s.out_name += 1; s.ev(s.reg, 0, "usu", s.out_name, "wl_output", 4)
    def drawing(s, t=1.0): n = s.frames; time.sleep(t); return s.frames - n
    def up(s, t=5):
        end = time.time() + t
        while not s.frames and time.time() < end: time.sleep(.02)
        return s.frames > 0
    def ended(s, t=1.0):
        try: return s.p.wait(t) == 0
        except subprocess.TimeoutExpired: return False
    def stop(s): s.p.send_signal(signal.SIGTERM); r = s.ended(); s.p.poll() is None and s.p.kill(); return r

ok = []
def check(what, good): ok.append(bool(good)); print(("ok    " if good else "FAIL  ") + what, flush=True)
def saver(name): f = Fake(name, ["screensaver"]); check(name + ": appears", f.up()); return f
def t_input(name, act):
    f = saver(name); act(f); check(name + ": ignored in the first second", f.drawing(.5) > 5)
    time.sleep(1); f.enter(500, 500); time.sleep(.1); act(f)
    check(name + ": closes", f.ended()); check(name + ": pid file removed", not os.path.exists(f.dir + "/futist-screensaver.pid"))
def t_mouse():
    f = saver("mouse"); f.enter(500, 500); time.sleep(1.2); f.move(505, 508)
    check("mouse: a small nudge does not close", f.drawing(.5) > 5); f.move(520, 500); check("mouse: a real movement closes", f.ended())
def t_monitor(kind):
    f = Fake("monitor-" + kind, [kind]); f.up(); f.unplug(); time.sleep(.3)
    check(kind + ": waits while the monitor is gone", f.drawing(1.5) == 0 and f.p.poll() is None)
    f.plug(); time.sleep(3.2 if kind == "portrait" else 1.5); check(kind + ": comes back with the monitor (%d windows)" % f.opened, f.opened == 2 and f.drawing() > 15)
    check(kind + ": stops when told to", f.stop())
def t_stuck():
    f = saver("stuck"); f.release = False; time.sleep(.5); check("stuck: no drawing into buffers in use", f.drawing(.5) == 0)
    f.release = True; [f.ev(b, 0) for b in f.hold]; f.hold.clear(); check("stuck: carries on afterwards", f.drawing() > 15); f.stop()
def t_twice():
    f = saver("twice"); e = dict(os.environ, XDG_RUNTIME_DIR=f.dir, WAYLAND_DISPLAY="wl")
    r = subprocess.run([BIN, "screensaver"], env=e, capture_output=True, text=True, timeout=5)
    check("twice: a second start steps aside", "already running" in r.stdout and f.drawing(.5) > 5); f.stop()
def t_panel():
    f = Fake("panel", ["portrait"]); f.up(); i = f.info
    check("panel: under windows, 560x760 at 40,128, clicks pass through",
          (i["level"], i["size"], i["anchor"], i["margin"], i["zone"], i["ns"]) == (1, (560, 760), (5,), (128, 0, 0, 40), (-1,), "futist-portrait") and f.info["input"][1] == "wl_region" and not i.get("region_filled") and "kbd" not in i)
    n = f.drawing(2); check("panel: 25 frames a second (%.1f)" % (n / 2), 46 <= n <= 52)
    open(f.dir + "/futist-screensaver.pid", "w").write(str(os.getpid())); time.sleep(3.3); check("panel: pauses under the screensaver", f.drawing() == 0)
    open(f.dir + "/futist-screensaver.pid", "w").write("999999999"); time.sleep(3.3); check("panel: a leftover pid file does not stop it", f.drawing() > 15)
    f.p.send_signal(signal.SIGUSR1); check("panel: survives a colour change signal", f.drawing() > 15)
    save(f, "panel"); f.stop()
def t_covered():
    f = Fake("covered", ["portrait"], pid=os.getpid()); f.up(); time.sleep(1)
    check("covered: one frame, then waits (%d)" % f.frames, f.frames == 1 and f.drawing() == 0)
    os.remove(f.dir + "/futist-screensaver.pid"); time.sleep(3.3); check("covered: starts once uncovered", f.drawing() > 15); f.stop()
def t_full():
    f = saver("full"); i = f.info; check("saver: on top, whole monitor, takes the keyboard", (i["level"], i["anchor"], i["kbd"], i["zone"]) == (3, (15,), (1,), (-1,)))
    time.sleep(2); save(f, "saver"); check("saver: stops when told to", f.stop())
def save(f, name):
    import cairo
    d, w, h = f.shown; cairo.ImageSurface.create_for_data(bytearray(d), cairo.FORMAT_RGB24, w, h).write_to_png(os.path.join(WORK, name + ".png"))
jobs = [lambda: t_input("key", Fake.key), lambda: t_input("click", Fake.click), lambda: t_input("scroll", Fake.scroll), t_mouse,
        lambda: t_monitor("screensaver"), lambda: t_monitor("portrait"), t_stuck, t_twice, t_panel, t_full, t_covered]
os.makedirs(WORK, exist_ok=True)
done = []
def guarded(j):
    try: j()
    except Exception as e: check("test crashed: %r" % e, False)
ts = [threading.Thread(target=guarded, args=(j,)) for j in jobs]
for a in range(0, len(ts), 6):
    [t.start() for t in ts[a:a + 6]]; [t.join() for t in ts[a:a + 6]]
print("%d of %d checks passed" % (sum(ok), len(ok))); sys.exit(not all(ok))
