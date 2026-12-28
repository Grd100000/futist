#!/usr/bin/env python3
"""The Rust helpers against their Python originals, side by side in a sandbox (own runtime folder, home, buses,
fake keyboard, ComfyUI, BlueZ, Hyprland and commands). Nothing real is touched.
logic and keys need the K8 Pro's files (keyboard/ and src/k8pro-firmware), which the public copy leaves out.
  python3 helpers.py HELPERS_BINARY EXAMPLE_BINARY WORK_DIR [logic keys comfy gamemode bluetooth]"""
import base64, http.server, importlib.util, json, os, pty, random, re, select, shutil, signal, socket, struct, subprocess, sys, threading, time, tty, types
BIN, EXAMPLE, WORK = (os.path.abspath(a) for a in sys.argv[1:4]); PARTS = sys.argv[4:] or ["logic", "keys", "comfy", "gamemode", "bluetooth"]
REAL = os.path.expanduser("~"); FUT = REAL + "/.config/noctalia/futist"
ok = []
def check(what, a, b=True):
    good = a == b; ok.append(good); print(("ok    " if good else "FAIL  ") + what, flush=True)
    if not good:
        a, b = (json.dumps(x, ensure_ascii=False, default=str) for x in (a, b))
        i = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b))); i = max(0, i - 150); print("   python: ", a[i:i + 500]); print("   rust:   ", b[i:i + 500], flush=True)

def load(path, name, **stubs):
    sys.modules.update(stubs); s = importlib.util.spec_from_file_location(name, path); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m

# ------------------------------------------------------------------ pure logic
def logic():
    r = random.Random(3)
    K = load(FUT + "/keyboard/futist-keys.py", "fkeys", orbitkb=types.SimpleNamespace())
    sys.path.insert(0, FUT + "/signals"); import futist_signals as FS
    clock = [1000.0]; K.time = types.SimpleNamespace(time=lambda: clock[0])
    pal = json.load(open(K.PALETTE)); pal["light"].pop("warm", None)
    keys = json.load(open(REAL + "/src/k8pro-firmware/orbit-ledmap.json"))
    rend = K.Renderer(keys); st = K.State(); st.palette = {m: pal[m] for m in ("light", "dark")}
    steps, frames, events = [], [], []
    s = dict(mode="dark", active=1, used=[], vram=None, bars=[0.] * 18, bars_at=0., player="none", agents={}, events=[], game=False)
    for n in range(6000):
        dt = r.choice([1 / 30, 1 / 30, .034, .2, .001]); clock[0] += dt
        if r.random() < .5: s["bars"] = [r.random() ** 2 if r.random() < .8 else 0. for _ in range(18)] if n // 300 % 3 else [0.] * 18; s["bars_at"] = clock[0]
        if r.random() < .02: s["mode"] = r.choice(["dark", "light"])
        if r.random() < .03: s["active"], s["used"] = r.randint(-98, 11), r.sample(range(1, 12), 4)
        if r.random() < .03: s["vram"] = r.choice([None, 0., .2, .59, .61, .84, .9, 1., r.random()])
        if r.random() < .02: s["player"] = r.choice(["playing", "paused", "none"])
        if r.random() < .01: s["game"] = not s["game"]
        if r.random() < .05:
            s["agents"] = {k: dict(state=r.choice(["idle", "working", "waiting", "done", "error"]), progress=r.choice([None, 0, .1, .4, .8, 1])) for k in ("claude", "agy", "comfy") if r.random() < .9}
        if r.random() < .03:
            events = (events + [dict(src=r.choice(["claude", "agy", "comfy", "x"]), kind=r.choice(["done", "error", "waiting", "odd"]), t=clock[0] - r.choice([0, .1, 3]), label="ü")])[-20:]; s["events"] = events
        steps.append(dict(s, dt=dt, now=clock[0]))
        st.mode, st.ws_active, st.ws_used, st.vram, st.bars, st.bars_time, st.player, st.agents, st.events, st.game = (s[k] if k != "used" else set(s[k]) for k in ("mode", "active", "used", "vram", "bars", "bars_at", "player", "agents", "events", "game"))
        if n == 0: rend.seen_event = 1000.0
        frames.append(sorted([k, list(v)] for k, v in rend.frame(st, dt).items()))
    docs = []
    for _ in range(1500):
        now = 1e6
        sess = lambda: {str(i): {k: v for k, v in dict(state=r.choice(["working", "waiting", "done", "error", "odd"]), updated=now - r.choice([0, 5, 179, 181, 1799, 1801, r.random() * 3000]), label="é%d" % i).items() if r.random() < .95 or k == "updated"} for i in range(r.randint(0, 4))}
        d = {"agents": {k: sess() for k in ("claude", "agy") if r.random() < .9}}
        if r.random() < .8: d["comfy"] = {k: v for k, v in dict(state=r.choice(["idle", "working", "done", "error"]), updated=now - r.choice([1, 500]), progress=r.choice([None, .3]), step="1/2", queue=2, label="x").items() if r.random() < .9}
        docs.append([d, now])
    G = re.compile(r"^(steam_app.*|gamescope)$")
    clients = [{"class": c, "contentType": t} for c in ("steam_app_1", "steam_app", "gamescope", "gamescope2", "xsteam_app_1", "", None, "steam") for t in ("none", "game", None)] + [{}]
    gpu = ["995,3,40,1000,16000\n", "980,3,40,1000,16000", "", "1000,1,2,3", "1000,1,2,3,0", "1000,a,2,3,4", "1001.5, 1, 2, 8, 16", "1000,1,2,3,4,5"]; secs = [0, 5.9, 59.99, 60, 61, 3599, 3600, 7322.5]
    tmp = WORK + "/gpu"
    def vram(t): open(tmp, "w").write(t); return K.read_vram(tmp, 1000.0)
    want = dict(frames=frames, summaries=[FS.summarize(d, n) for d, n in docs], games=[bool(G.match(c.get("class") or "") or c.get("contentType") == "game") for c in clients], vram=[vram(t) for t in gpu], durations=[FS.fmt_dur(x) for x in secs])
    got = json.loads(subprocess.run([EXAMPLE], input=json.dumps(dict(map=keys, palette=pal, start=1000.0, steps=steps, docs=docs, clients=clients, gpu=gpu, secs=secs)), capture_output=True, text=True, check=True).stdout)
    bad = sum(a != b for f, g in zip(frames, got["frames"]) for a, b in zip(f, g)); n = sum(map(len, frames))
    print("logic: %d keyboard frames, %d key colours, %d different; %d distinct frames" % (len(frames), n, bad, len({json.dumps(f) for f in frames})))
    for k in want: check("logic: " + k, want[k], got[k])

# ------------------------------------------------------------------ sandbox
FAKE = {
    "log": '#!/bin/sh\nprintf \'%s\\n\' "$(basename "$0") $*" >> "$SANDBOX/calls"\n',
    "noctalia": '\ncase "$*" in *theme-mode-get*) cat "$SANDBOX/mode";; esac\n', "notify-send": "\n", "qs": '\ncase "$*" in *dndStatus*) cat "$SANDBOX/dnd";; esac\n',
    "hyprctl": '#!/usr/bin/env python3\nimport os,socket,sys\ns=socket.socket(socket.AF_UNIX); s.connect(os.environ["SANDBOX"]+"/hypr/test/.socket.sock"); s.sendall(("j/"+sys.argv[2]).encode())\nwhile d:=s.recv(65536): sys.stdout.write(d.decode())\n',
    "cava": '#!/usr/bin/env python3\nimport os,sys,time\nwhile True:\n    n=int(open(os.environ["SANDBOX"]+"/bars").read() or 0); sys.stdout.buffer.write(bytes([n]*18)); sys.stdout.flush(); time.sleep(.025)\n',
}
class Box:
    def __init__(s, name):
        s.dir = os.path.join(WORK, name); shutil.rmtree(s.dir, ignore_errors=True); os.makedirs(s.dir + "/bin", 0o700); os.makedirs(s.dir + "/hypr/test"); s.name, s.procs = name, []
        h = s.home = s.dir + "/home"; os.makedirs(h + "/.local/state/futist"); os.makedirs(h + "/.config"); os.makedirs(h + "/src")
        os.symlink(REAL + "/.config/noctalia", h + "/.config/noctalia"); os.symlink(REAL + "/src/k8pro-firmware", h + "/src/k8pro-firmware")
        shutil.copy(REAL + "/.local/state/futist/palette.json", h + "/.local/state/futist/")
        for k, v in FAKE.items():
            if k != "log":
                open(s.dir + "/bin/" + k, "w").write(v if v.startswith("#!") else FAKE["log"] + v); os.chmod(s.dir + "/bin/" + k, 0o755)
        s.put("mode", "dark\n"); s.put("dnd", "off\n"); s.put("bars", "0"); s.put("calls", "")
        s.ask = {"clients": [], "workspaces": [], "activeworkspace": {"id": 1}}; s.subs = []
        for n, f in ((".socket.sock", s.answer), (".socket2.sock", s.subs.append)):
            l = socket.socket(socket.AF_UNIX); cwd = os.open(s.dir + "/hypr/test", os.O_RDONLY); l.bind("/proc/self/fd/%d/%s" % (cwd, n)); os.close(cwd); l.listen(); threading.Thread(target=s.serve, args=(l, f), daemon=True).start()
        s.env = dict(os.environ, SANDBOX=s.dir, HOME=h, PATH=s.dir + "/bin:" + os.environ["PATH"], XDG_RUNTIME_DIR=s.dir, HYPRLAND_INSTANCE_SIGNATURE="test", PYTHONUNBUFFERED="1")
        for k in ("DBUS_SESSION_BUS_ADDRESS", "DBUS_SYSTEM_BUS_ADDRESS"): s.env[k] = "unix:path=/nonexistent"
    def serve(s, l, f):
        while True: c, _ = l.accept(); f(c)
    def answer(s, c): q = c.recv(200).decode().split("/")[-1]; c.sendall(json.dumps(s.ask.get(q, [])).encode()); c.close()
    def event(s, line): [c.sendall((line + "\n").encode()) for c in s.subs]
    def put(s, f, t):
        with open(s.dir + "/" + f + ".new", "w") as o: o.write(t)
        os.replace(s.dir + "/" + f + ".new", s.dir + "/" + f)
    def calls(s): t = [l for l in open(s.dir + "/calls").read().splitlines() if "theme-mode" not in l]; return t
    def bus(s, *keys):
        p = subprocess.Popen(["dbus-daemon", "--session", "--print-address", "--nofork"], stdout=subprocess.PIPE, text=True, stderr=subprocess.DEVNULL); s.procs.append(p); a = p.stdout.readline().strip()
        for k in keys: s.env[k] = a
        return a
    def start(s, cmd, **env): s.log = open(s.dir + "/log", "w"); s.p = subprocess.Popen(cmd, env=dict(s.env, **env), stdout=s.log, stderr=s.log); s.procs.append(s.p)
    def mem(s): t = open("/proc/%d/smaps_rollup" % s.p.pid).read(); return sum(int(re.search(r"^%s:\s+(\d+)" % k, t, re.M)[1]) for k in ("Pss", "SwapPss")) / 1024
    def cpu(s): f = open("/proc/%d/stat" % s.p.pid).read().rsplit(")", 1)[1].split(); return int(f[11]) + int(f[12])
    def end(s, sig=signal.SIGTERM):
        s.p.send_signal(sig)
        try: r = s.p.wait(5)
        except subprocess.TimeoutExpired: r = "did not stop"
        for p in s.procs:
            if p.poll() is None: p.kill()
        return r
def pair(name): return Box(name + "-py"), Box(name + "-rs")
def both(boxes, f): ts = [threading.Thread(target=f, args=(b,)) for b in boxes]; [t.start() for t in ts]; [t.join() for t in ts]
def usage(name, boxes, secs=5):
    c = [b.cpu() for b in boxes]; time.sleep(secs); print("%-10s python %5.1f MB %4.1f %% cpu | rust %5.1f MB %4.1f %% cpu" % ((name,) + tuple(v for b, a in zip(boxes, c) for v in (b.mem(), (b.cpu() - a) / secs))), flush=True)

# ------------------------------------------------------------------ keyboard
class FakeKeyboard(threading.Thread):
    """Speaks the Orbit firmware's side of raw HID over a pty."""
    def __init__(s):
        super().__init__(daemon=True); s.m, sl = pty.openpty(); tty.setraw(s.m); tty.setraw(sl); s.sl = sl; s.path = os.ttyname(sl)
        s.leds, s.effect, s.host, s.cmds, s.shows = [[0, 0, 0]] * 87, 0, False, [], 0; s.start()
    def run(s):
        buf = b""
        while True:
            try: buf += os.read(s.m, 4096)
            except OSError: return
            while len(buf) >= 33:
                p, buf = buf[1:33], buf[33:]; r = bytearray(p)
                if p[0] == 8: r[3] = s.effect; s.cmds.append("effect?")
                else:
                    c = p[2]
                    if c == 5: r[3], r[4] = 1, 87
                    if c == 2: s.host = True
                    if c == 3: s.host = False
                    if c == 1:
                        for i in range(p[4]): s.leds[p[3] + i] = list(p[5 + 3 * i:8 + 3 * i])
                        s.shows += 1
                    if c != 1 and (not s.cmds or s.cmds[-1] != c): s.cmds.append(c)
                    r[31] = int(s.host)
                os.write(s.m, b"\xaa" * 32 if s.shows % 50 == 1 and p[0] == 7 and p[2] == 1 and p[3] == 0 else b""); os.write(s.m, bytes(r))     # now and then someone else's answer first
HID = '''import os,select
def enumerate(v,p): return [dict(usage_page=0xFF60,path=os.environ["FUTIST_HIDRAW"])]
class Device:
    def __init__(s,path): s.fd=os.open(path,os.O_RDWR|os.O_NOCTTY)
    def write(s,b): return os.write(s.fd,b)
    def read(s,n,t): return os.read(s.fd,n) if select.select([s.fd],[],[],t/1000)[0] else b""
    def close(s): os.close(s.fd)
'''
PLAYER = '''import sys
from gi.repository import Gio, GLib
st=["Playing"]
X="<node><interface name='org.mpris.MediaPlayer2.Player'><property name='PlaybackStatus' type='s' access='read'/></interface></node>"
c=Gio.bus_get_sync(Gio.BusType.SESSION,None); c.register_object("/org/mpris/MediaPlayer2",Gio.DBusNodeInfo.new_for_xml(X).interfaces[0],None,lambda *a:GLib.Variant("s",st[0]),None)
Gio.bus_own_name_on_connection(c,"org.mpris.MediaPlayer2.fake",0,None,None)
def line(ch,cond):
    st[0]=sys.stdin.readline().strip()
    if not st[0]: return False
    c.emit_signal(None,"/org/mpris/MediaPlayer2","org.freedesktop.DBus.Properties","PropertiesChanged",GLib.Variant("(sa{sv}as)",("org.mpris.MediaPlayer2.Player",{"PlaybackStatus":GLib.Variant("s",st[0])},[]))); return True
GLib.io_add_watch(sys.stdin.fileno(),GLib.IO_IN,line); GLib.MainLoop().run()
'''
def t_keys():
    py, rs = boxes = pair("keys"); seen = {}
    def one(b):
        b.kb = FakeKeyboard(); b.bus("DBUS_SESSION_BUS_ADDRESS"); open(b.dir + "/hid.py", "w").write(HID); out = seen[b.name] = {}
        pl = subprocess.Popen(["python3", "-c", PLAYER], env=b.env, stdin=subprocess.PIPE, text=True); b.procs.append(pl)
        b.ask.update(workspaces=[dict(id=1, windows=2), dict(id=3, windows=1), dict(id=4, windows=0)], activeworkspace=dict(id=3))
        cmd = ["python3", FUT + "/keyboard/futist-keys.py"] if b is py else [BIN, "keys"]
        gpu = lambda v: b.put("futist-gpu", "%d,5,40,%d,16000\n" % (time.time(), v))
        gpu(4000); b.start(cmd, FUTIST_HIDRAW=b.kb.path, PYTHONPATH=b.dir)
        def snap(n, wait=4.5, vram=4000):
            end = time.time() + wait
            while time.time() < end: gpu(vram); time.sleep(.5)
            out[n] = [list(map(int, l)) for l in b.kb.leds]
        sig = lambda agents, events=(): b.put("futist-signals.json", json.dumps(dict(summary=agents, events=list(events))))
        snap("idle", 6)
        b.ask["activeworkspace"] = dict(id=7); b.event("workspacev2>>7,7"); snap("workspace changed", 1.5)
        snap("card nearly full", 5, 15500)
        b.put("bars", "128"); snap("music", 7); pl.stdin.write("Paused\n"); pl.stdin.flush(); b.put("bars", "0"); snap("paused player", 13)
        pl.stdin.write("Playing\n"); pl.stdin.flush(); sig(dict(claude=dict(state="done"), agy=dict(state="error"), comfy=dict(state="idle")), [dict(src="claude", kind="done", t=time.time(), label="")]); time.sleep(.6)
        b.rippled = b.kb.shows; snap("agents finished", 4)
        open(b.dir + "/futist-game", "w").close(); snap("game", 2); os.remove(b.dir + "/futist-game"); snap("game over", 3)
        b.kb.host, b.kb.effect = False, 5; time.sleep(3); n = b.kb.shows; time.sleep(2); out["hands off for another effect"] = b.kb.shows == n
        b.kb.effect = 0; snap("Futist effect again", 3)
        b.put("mode", "light\n"); b.p.send_signal(signal.SIGUSR1); snap("light mode", 3)
    both(boxes, one)
    for n in seen[py.name]: check("keys: " + n, seen[py.name][n], seen[rs.name][n])
    check("keys: the pictures differ from each other", len({json.dumps(v) for v in seen[rs.name].values()}), 9)  # 10, and "effect again" = "game over" = "agents finished"; check("keys: did hand over", seen[rs.name]["hands off for another effect"])
    usage("keys", boxes)
    r = [b.end() for b in boxes]; check("keys: stops cleanly", r, [0, 0]); check("keys: gives the keyboard back", [b.kb.cmds[-1] for b in boxes], [3, 3])
    check("keys: other commands", [c for c in py.kb.cmds if c not in ("effect?", 7)], [c for c in rs.kb.cmds if c not in ("effect?", 7)])
    print("   rust log:", open(rs.dir + "/log").read().strip().replace("\n", " | "))

# ------------------------------------------------------------------ ComfyUI
PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")
class Comfy:
    def __init__(s):
        s.q, s.pend, s.hist, s.ws, s.paths, s.chunked = [], 0, {}, [], [], False; me = s
        class H(http.server.BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"
            def log_message(*a): pass
            def do_GET(h):
                me.paths.append(h.path)
                if h.path.startswith("/ws"):
                    h.wfile.write(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nX: y\r\n\r\n"); me.ws.append(h.wfile); threading.Event().wait(); return
                body, kind = (json.dumps(dict(queue_running=me.q, queue_pending=[0] * me.pend)), "application/json") if h.path == "/queue" else (json.dumps(me.hist), "application/json") if h.path.startswith("/history/") else (PNG, "image/png")
                body = body if isinstance(body, bytes) else body.encode()
                h.send_response(200 if not (h.path.startswith("/view") and "missing" in h.path) else 404); h.send_header("Content-Type", kind)
                if me.chunked: h.send_header("Transfer-Encoding", "chunked"); h.end_headers(); [h.wfile.write(b"%x\r\n%s\r\n" % (len(p), p)) for p in (body[i:i + 37] for i in range(0, len(body), 37))]; h.wfile.write(b"0\r\n\r\n")
                else: h.send_header("Content-Length", str(len(body))); h.end_headers(); h.wfile.write(body)
        s.srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H); s.srv.daemon_threads = True; s.port = s.srv.server_port; threading.Thread(target=s.srv.serve_forever, daemon=True).start()
    def send(s, m, op=1):
        b = m if isinstance(m, bytes) else json.dumps(m).encode(); n = len(b)
        for w in s.ws: w.write(bytes([0x80 | op]) + (bytes([n]) if n < 126 else struct.pack(">BH", 126, n) if n < 65536 else struct.pack(">BQ", 127, n)) + b); w.flush()
def t_comfy():
    py, rs = boxes = pair("comfy"); seen = {}; t0 = time.time()
    def one(b):
        c = b.c = Comfy(); out = seen[b.name] = {}
        old = dict(agents=dict(claude=dict(a=dict(state="working", updated=t0, label="ü"), old=dict(state="done", updated=time.time() - 30000))), events=[dict(src="agy", kind="done", t=1798416210.8961835, label=str(i)) for i in range(25)], mine={"z": 1, "a": 2})
        b.put("futist-signals.json", json.dumps(old))
        run = "import sys,importlib.util as u; s=u.spec_from_file_location('w',%r); m=u.module_from_spec(s); s.loader.exec_module(m); m.PORT=%d; m.BASE='http://127.0.0.1:%d'; m.main()" % (FUT + "/signals/comfy-watch.py", c.port, c.port)
        b.start(["python3", "-c", run] if b is py else [BIN, "comfy"], FUTIST_COMFY_PORT=str(c.port))
        def snap(n, wait=2.6):
            time.sleep(wait); d = json.load(open(b.dir + "/futist-signals.json")); stamps = [d["t"], d.get("comfy", {}).get("updated", 0), d["summary"]["comfy"]["since"]]
            for x in (d, d.get("comfy", {})): [x.pop(k, None) for k in ("t", "updated", "started")]
            d["summary"]["comfy"].pop("since"); [e.pop("t") for e in d["events"] if e["src"] == "comfy"]
            out[n] = d; out[n + " (times)"] = all(t == 0 or abs(t - time.time()) < 4 for t in stamps)
        def msg(i, nodes): c.send(dict(type="progress_state", data=dict(prompt_id=i, nodes=nodes)))
        g = lambda *p: {str(9 - i): dict(inputs=dict(filename_prefix=x) if x is not None else dict(seed=1)) for i, x in enumerate(p)}
        snap("nothing running")
        c.q, c.pend = [[0, "id 1/ü", g(None, "", "dir/first", "second"), {}, []]], 2; snap("render starts")
        c.send(b"\1\2" * 90000, 2); msg("id 1/ü", {"a": dict(state="finished"), "b": dict(state="running", value=3, max=12)}); snap("sampling step", .8)
        msg("id 1/ü", {"a": dict(state="finished"), "b": dict(state="finished"), "c": dict(state="running", value=0, max=1)}); c.send({"type": "status", "data": {}}); snap("by node", .8)
        msg("other", {str(i): dict(state="finished", pad="x" * 9000) for i in range(9)}); snap("someone else's, long message", .8)
        c.hist = {"id 1/ü": dict(status=dict(status_str="success", completed=True, messages=[["execution_start", {}]]), outputs={"7": dict(images=[dict(filename="tmp.png", subfolder="", type="temp"), dict(filename="missing é&.png", subfolder="a b/c", type="output"), dict(filename="ok 1.PNG", subfolder="ü", type="output")], other=[True]), "3": dict(gifs=[dict(filename="v.txt", type="output")], n=4)})}
        c.q, c.pend = [], 0; snap("done", 4)
        c.chunked = True; c.q = [[0, "two", g("x"), {}, []], [1, "three", g(None), {}, []]]; snap("two at once")
        c.hist = {"two": dict(status=dict(status_str="error", completed=False, messages=[["execution_error", dict(exception_message=" out of memory é" * 20)]]), outputs={}), "three": dict(status=dict(status_str="success", completed=True), outputs={})}
        c.q = c.q[1:]; snap("one failed", 3); c.q = []; c.hist["three"]["status"]["messages"] = [["execution_interrupted", {}]]; snap("one interrupted", 3)
        c.q = [[0, "four", g("late"), {}, []]]; snap("another"); usage_after.append(b); c.srv.shutdown(); c.srv.server_close(); snap("ComfyUI goes away", 3)
    usage_after = []
    both(boxes, one)
    for n in seen[py.name]: check("comfy: " + n, seen[py.name][n], seen[rs.name][n])
    norm = lambda b: [re.sub(r"after \d+s", "after Ns", l).replace(b.dir, "") for l in b.calls()]
    check("comfy: notifications (%d)" % len(norm(rs)), norm(py), norm(rs)); check("comfy: there were three notifications", len(norm(rs)), 3)
    q = lambda b: sorted({p for p in b.c.paths if not p.startswith("/queue")}); check("comfy: requests", q(py), q(rs))
    check("comfy: thumbnails", [os.path.getsize(b.home + "/.cache/futist-signals/comfy-last.png") for b in boxes][0], [os.path.getsize(b.home + "/.cache/futist-signals/comfy-last.png") for b in boxes][1])
    usage("comfy", boxes); [b.end() for b in boxes]; print("   notifications:", *norm(rs), sep="\n     ")

# ------------------------------------------------------------------ game mode
def t_gamemode():
    py, rs = boxes = pair("gamemode"); seen = {}
    def one(b):
        out = seen[b.name] = {}; b.put("futist-game", "stale")
        b.start(["python3", FUT + "/gamemode/futist-gamemode.py"] if b is py else [BIN, "gamemode"])
        def snap(n, wait=1.6): time.sleep(wait); out[n] = dict(flag=os.path.exists(b.dir + "/futist-game"), calls=[c for c in b.calls()]); b.put("calls", "")
        win = lambda *c: b.ask.update(clients=[{"class": x, "contentType": "none"} for x in c])
        snap("start"); win("kitty"); b.event("openwindow>>1,1,kitty,x"); snap("ordinary window")
        win("kitty", "steam_app_42"); b.event("openwindow>>2,1,steam_app_42,x"); snap("game opens")
        b.p.send_signal(signal.SIGUSR1); snap("off by hand"); b.event("windowtitlev2>>1,x"); snap("title changes, stays off")
        win("kitty"); b.event("closewindow>>2"); snap("game closes"); b.put("dnd", "on\n"); b.p.send_signal(signal.SIGUSR1); snap("on by hand")
        b.event("activewindow>>x,y"); snap("focus change does nothing"); b.p.send_signal(signal.SIGUSR1); snap("off by hand, Do Not Disturb was on")
        b.ask.update(clients=[{"class": "x", "contentType": "game"}]); [c.close() for c in b.subs]; b.subs.clear(); snap("Hyprland link lost, game found on return", 5)
    both(boxes, one)
    for n in seen[py.name]: check("gamemode: " + n, seen[py.name][n], seen[rs.name][n])
    usage("gamemode", boxes); r = [b.end() for b in boxes]; check("gamemode: stops and cleans up", r + [os.path.exists(b.dir + "/futist-game") for b in boxes], [0, 0, False, False])
    check("gamemode: last calls", py.calls(), rs.calls()); check("gamemode: did something", seen[rs.name]["game opens"]["flag"] and len(seen[rs.name]["game opens"]["calls"]) == 4)

# ------------------------------------------------------------------ Bluetooth
BLUEZ = r'''import json,os,sys,time
from gi.repository import Gio, GLib
A="/dev/futist/BtAgent"; I="org.bluez.Agent1"; D="/org/bluez/hci0/dev_1"; N="/org/bluez/hci0/dev_none"
c=Gio.bus_get_sync(Gio.BusType.SYSTEM,None); reg=[]; agent=[None]; lines=[]
X="<node><interface name='org.bluez.AgentManager1'><method name='RegisterAgent'><arg type='o' direction='in'/><arg type='s' direction='in'/></method><method name='RequestDefaultAgent'><arg type='o' direction='in'/></method></interface></node>"
Y="<node><interface name='org.bluez.Device1'><property name='Alias' type='s' access='read'/><property name='Address' type='s' access='read'/><property name='Icon' type='s' access='read'/><property name='RSSI' type='n' access='read'/><property name='UUIDs' type='as' access='read'/></interface></node>"
def man(conn,snd,p,i,m,a,inv):
    out(["manager",m,list(a.unpack())])
    if m=="RegisterAgent":
        if agent[0]==snd: inv.return_dbus_error("org.bluez.Error.AlreadyExists","Already Exists"); return
        agent[0]=snd
    inv.return_value(None)
def out(x): print(json.dumps(x,ensure_ascii=False),flush=True)
def prop(conn,s,p,i,k): return {"Alias":GLib.Variant("s","Comando é"),"Address":GLib.Variant("s","AA:BB"),"Icon":GLib.Variant("s","input-gaming"),"RSSI":GLib.Variant("n",-40),"UUIDs":GLib.Variant("as",["a","b"])}[k]
c.register_object("/org/bluez",Gio.DBusNodeInfo.new_for_xml(X).interfaces[0],man,None,None); c.register_object(D,Gio.DBusNodeInfo.new_for_xml(Y).interfaces[0],None,prop,None)
own=lambda: Gio.bus_own_name_on_connection(c,"org.bluez",0,None,None)
nid=[own()]
def call(tag,m,sig,*a):
    def done(src,res):
        try: r=list(c.call_finish(res).unpack())
        except GLib.Error as e: r=e.message
        out(["reply",tag,m,r])
    c.call(agent[0],A,I,m,GLib.Variant(sig,a) if sig else None,None,0,100000,None,done)
def line(ch,cond):
    l=sys.stdin.readline()
    if not l: return False
    x=json.loads(l)
    if x=="restart": Gio.bus_unown_name(nid[0]); agent[0]=None; GLib.timeout_add(500,lambda:(nid.__setitem__(0,own()),False)[1])
    else: call(*x)
    return True
GLib.io_add_watch(sys.stdin.fileno(),GLib.IO_IN,line); out("up"); GLib.MainLoop().run()
'''
def t_bluetooth():
    py, rs = boxes = pair("bluetooth"); seen = {}; D = "/org/bluez/hci0/dev_1"
    def one(b):
        b.bus("DBUS_SYSTEM_BUS_ADDRESS"); out = seen[b.name] = {}; heard = []
        bz = subprocess.Popen(["python3", "-c", BLUEZ], env=b.env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); b.procs.append(bz)
        bz.stdout.readline(); threading.Thread(target=lambda: [heard.append(json.loads(l)) for l in bz.stdout], daemon=True).start()
        b.put("futist-bt-request.json", '{"id": 99}'); open(b.dir + "/futist-bt-answer", "w").close()
        b.start(["python3", FUT + "/bluetooth/futist-bt-agent.py"] if b is py else [BIN, "bluetooth"])
        def say(x): bz.stdin.write(json.dumps(x) + "\n"); bz.stdin.flush()
        def snap(n, wait=.8):
            time.sleep(wait); f = b.dir + "/futist-bt-request.json"; out[n] = dict(request=json.load(open(f)) if os.path.exists(f) else None, bus=list(heard), calls=b.calls()); heard.clear(); b.put("calls", "")
        def ans(t): fd = os.open(b.dir + "/futist-bt-answer", os.O_WRONLY | os.O_NONBLOCK); os.write(fd, t.encode()); os.close(fd)
        snap("registers, clears an old question", 2.5)
        say(["a", "RequestConfirmation", "(ou)", D, 1234]); snap("compare a code"); ans("1 yes\n"); snap("yes")
        say(["b", "RequestAuthorization", "(o)", D]); snap("allow pairing"); ans("2 no\n"); snap("no")
        say(["c", "RequestPinCode", "(o)", "/org/bluez/hci0/dev_none"]); snap("PIN, unknown device"); ans("junk\n7 yes\n\n3 pin 00a42\n"); snap("junk lines, then the PIN")
        say(["d", "RequestPasskey", "(o)", D]); snap("passkey"); ans("4 pin 004711\n"); snap("passkey typed")
        say(["e", "RequestPasskey", "(o)", D]); time.sleep(.5); ans("5 pin abc\n"); snap("passkey that is no number")
        say(["f", "DisplayPinCode", "(os)", D, "55é"]); snap("show a PIN"); say(["g", "DisplayPasskey", "(ouq)", D, 77, 0]); snap("show a passkey")
        say(["h", "AuthorizeService", "(os)", D, "0000-110b"]); snap("allow a service"); say(["i", "Cancel", None]); snap("device cancels")
        say(["j", "RequestConfirmation", "(ou)", D, 1]); say(["k", "RequestAuthorization", "(o)", D]); snap("two at once"); ans("10 yes\n9 yes\n"); snap("answered in the other order")
        say(["l", "Release", None]); say(["m", "Nonsense", None]); snap("release and nonsense")
        say(["n", "RequestAuthorization", "(o)", D]); snap("a question left alone"); snap("still there after 50 s", 50); snap("given up after 60 s", 11)
        heard.clear(); say("restart"); snap("BlueZ restarts", 3)
    both(boxes, one)
    def tidy(x):      # when the 20-second renewals fall and how each library words an error is not the point
        x = json.loads(json.dumps(x))
        for v in x.values():
            v["bus"] = sorted((e for e in v["bus"] if e[:2] != ["manager", "RequestDefaultAgent"]), key=str); v["asks_default"] = False
            for e in v["bus"]:
                if e[0] == "reply" and e[1] == "m": e[3] = "UnknownMethod" in e[3]
            v["calls"].sort()
        return x
    a, r = tidy(seen[py.name]), tidy(seen[rs.name])
    for n in a: check("bluetooth: " + n, a[n], r[n])
    for n in ("registers, clears an old question", "BlueZ restarts", "still there after 50 s"): check("bluetooth: asks to be the default agent (%s)" % n, [any(e[1] == "RequestDefaultAgent" for e in s[n]["bus"]) for s in seen.values()], [True, True])
    usage("bluetooth", boxes); check("bluetooth: stops", rs.end(), 0); py.end()

shutil.rmtree(WORK, ignore_errors=True); os.makedirs(WORK)
jobs = {"logic": logic, "keys": t_keys, "comfy": t_comfy, "gamemode": t_gamemode, "bluetooth": t_bluetooth}
def guard(n):
    try: jobs[n]()
    except Exception as e: import traceback; traceback.print_exc(); check("%s: test crashed: %r" % (n, e), False)
if "logic" in PARTS: guard("logic")
ts = [threading.Thread(target=guard, args=(n,)) for n in PARTS if n != "logic"]; [t.start() for t in ts]; [t.join() for t in ts]
print("%d of %d checks passed" % (sum(ok), len(ok))); sys.stdout.flush(); os._exit(not all(ok))
